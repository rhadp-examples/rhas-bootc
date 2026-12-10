<!-- Generated from 01-ota-updates.prd.json. Do not edit: change that file, or run specp 01-ota-updates.prd.json --render. -->

# Update AutoSD vehicles over the air, from the OS image to the apps in QM

## Intent

Demonstrate over-the-air updates for bootc-based AutoSD vehicles with a QM partition: each vehicle reports what it runs, a cloud fleet service decides what it should run per vehicle type, fleet and vehicle, and agents in the safety partition and in QM bring the OS image, the nested app containers and their configuration to that state, either automatically or only once the vehicle and an operator approve, and return to the last working state on their own when an update fails.

## Goals

- For every enrolled vehicle, the dashboard and `otactl vehicle show <vin>` show the booted, staged and rollback OS image digests and versions and, for every app in QM, its class, revision, image digest and health, no later than 60 s after any of them changes on the vehicle.
- Assigning a release that changes an app's image or config to a fleet in automatic mode brings every online member to that revision without a reboot, and each member's inventory ends in `Updated` for that app.
- Assigning a release with a new OS image reboots each member into it; an image that fails to boot or fails the post-boot health check brings the vehicle back to the previous image with no operator action, on QEMU via Jumpstarter and on the TI SK-AM69.
- In safe mode, no app restart and no reboot happens until both the operator and the vehicle-state service approve it, while a config change that needs no restart applies without approval.
- An operator's "update now" reaches an online vehicle and starts its reconcile within 10 s.
- Connecting a trailer (an in-vehicle signal) starts the pre-staged, entitled trailer feature within 10 s, also while the vehicle has no cloud connection.
- The demo runs with at least two vehicle types, three fleets, two real AutoSD instances and 50 simulated vehicles at once.
- `oc apply -k` on an empty OpenShift namespace brings up the whole cloud side (fleet service, Zenoh router, dashboard, simulated vehicles), and the dashboard opens after an OpenShift login.

## Non-goals

- Changing configuration on the host (safety partition). Host configuration ships only inside the OS image.
- Staged rollouts (canary batches, success thresholds, disruption budgets). A release assigned to a fleet goes to every member. A later PRD.
- Image deltas, download windows and schedules, and metered-network handling. Downloads start as soon as an update is detected.
- Delivering secrets (credentials, certificates) to apps. The only key material handled is the vehicle's own identity.
- Signing images and verifying signatures. The vehicle accepts only digest-pinned images of its own vehicle type; signing with cosign and verifying on the vehicle is a later PRD.
- Authenticating `otactl` and the fleet service's operator API: both are open to anyone who can reach them on the cluster. Only the dashboard asks for a login (OpenShift's); per-user roles and permissions are a later PRD.
- Renewing and revoking vehicle certificates. A certificate is valid for 365 days; deleting a vehicle does not revoke it.
- The Qualcomm SA8775P and its A/B-slot bootloader. It follows the TI SK-AM69 in a later PRD.
- Updating, restarting or reconfiguring the QM partition itself apart from the OS image. QM changes only with the OS.
- A driver-facing approval prompt (HMI). Approval comes from the vehicle-state service and the operator.
- Compatibility with the flightctl API. The data model follows flightctl's (vehicle spec and status, fleets, templates) so a later move is possible, but no flightctl client or server is used.
- SOME/IP, MQTT and BlueChi. All OTA messages go over uProtocol on Zenoh.
- A functional-safety argument (freedom from interference, ASIL). The partition split is shown, not certified.
- The design-system template's Cloudflare Workers target and its Google sign-in. The dashboard ships only as a container on OpenShift.

## Background

- The repository builds two AutoSD bootc images with `caib` from templated manifests: `manifests/bootc-qm.tmpl.yml` runs the number-station app inside the QM partition, `manifests/bootc-noqm.tmpl.yml` runs it on the host. In both, the app's image is baked into the OS image (`qm.content.container_images` or `content.container_images`), its tag set at build time from the image's `org.opencontainers.image.revision` label by the `inventory` target of the `Makefile` and `gomplate`. Changing the app today means building and installing a new OS image; nothing on the vehicle checks for, downloads or reports updates.
- number-station (`src/number-station`) is a Rust app started by the quadlet `number-station.container`. It reads its TOML config once at startup from `NUMBER_STATION_CONFIG`, default `/etc/number-station/number-station.toml` inside the image, so a config change takes effect only on restart. It is the app the demo updates.
- QM is a container started by `qmc` with `crun`, with its own systemd and podman; the apps in it are nested containers, invisible to host podman. Its writable state lives under `/var/qm` and survives an OS rollback; its root filesystem is part of the OS image. The README describes inspecting it with `nsenter`.
- Tekton pipelines run by Pipelines as Code on an OpenShift cluster build the images and boot them on QEMU through Jumpstarter (`.tekton/pr-build-qm.yaml`, `tests/boot_test.py`). No tracked pipeline signs the images today.
- Two projects shaped the design. flightctl's device spec and status, fleets with label selectors and templates, and its update states are the model for the fleet service. shetze/auto-apps shows how a host service and a QM service share a socket directory mounted into QM through `/etc/qmc.conf.d`, and how a privileged host helper accepts only an allowlist of operations from QM.
- agent-fox-dev/webui-design-system is a template to copy, not a package to depend on: a design system (Tailwind CSS v4, shadcn/ui components, light and dark following the system), an application frame with tabs, sample pages, a Hono server on Node.js 22 that serves the site and an API, and Google sign-in. Its container listens on 8080, answers `GET /healthz`, keeps no state, and needs `PUBLIC_ORIGIN` behind a proxy that ends TLS.

## Requirements

### Flow: Vehicle enrollment and identity

A new AutoSD instance gets a unique identity and joins the fleet service only after an operator approves it.

When the QM agent starts and the vehicle has no identity, it generates a key pair and sends an enrollment request carrying the vehicle's VIN (the host's machine id, 32 hexadecimal characters, which the host agent supplies), its vehicle type (read from the booted OS image's `vehicle.type` label, new) and its hardware architecture. The request appears in `otactl enrollment list` and on the dashboard as `Pending` within 10 s. An instance that is reflashed gets a new machine id and enrolls as a new vehicle; the old one stays until the operator deletes it.

When the operator approves a pending request (`otactl enrollment approve <vin> [--label k=v ...]` or the dashboard), the fleet service issues a client certificate, valid for 365 days, whose common name is the VIN, and the vehicle receives it within 30 s if it is online. The vehicle then shows as `Enrolled` with its type and labels, and its first inventory report follows.

Failures: a denied request is shown to the vehicle as `Rejected` with the operator's reason; the agent sends a new request no sooner than 1 h later. A request whose VIN is already enrolled under another key is refused with `vin-in-use`. A request whose vehicle type the fleet service does not know stays `Pending`, and approving it is refused with `unknown-vehicle-type` until the type exists. While the fleet service is unreachable, the agent retries with a back-off capped at 5 min and applies no update.

### Inventory reporting

Every enrolled vehicle reports what it runs, so an operator can see each vehicle's actual state beside its desired state.

The inventory holds: the booted, staged and rollback OS image references with digest and version; QM's state (`Running` or `Stopped`); for each app in QM its name, class, revision, image digest, image revision label, config digest, unit state and health; the vehicle's update mode; the update state of each pending change with its reason; pending approvals; active and staged features; and the current in-vehicle signals. The host agent supplies the OS and QM part, the QM agent the rest.

The vehicle sends its inventory on every change and at least every 60 s. The fleet service keeps the last report with its time, and shows a vehicle as `Offline` when no report arrived for 180 s. `otactl vehicle show <vin>` prints it, in JSON with `--json`.

Failures: when the host agent does not answer the QM agent within 5 s, the inventory is sent with the OS part marked `Unknown`, reason `host-agent-unreachable`. When the QM agent is down, no inventory reaches the fleet service and the vehicle turns `Offline` after 180 s.

### Vehicle types, fleets, releases and desired state

The fleet service decides what each vehicle should run.

A vehicle type has a name, an OS image repository and an architecture, and may name a default release. The demo has at least the types built from `bootc-qm` and `bootc-noqm`.

A release is immutable and belongs to one vehicle type. It names the OS image by digest and lists apps, each with its class (platform-bound, independent, feature-on-demand), image digest (independent and feature-on-demand apps), config files, activation mode (`restart`, `reload`, `none`) and minimum OS version. Creating a release (`otactl release create <file>`) is refused with `not-pinned` when an image is named by tag rather than digest and with `unknown-vehicle-type` for a type that does not exist.

A fleet has a name, one vehicle type, a label selector, a release, an update mode (automatic or safe; a vehicle may override it) and config values. A vehicle belongs to at most one fleet. A vehicle matched by two fleets' selectors is a member of neither, is shown with `fleet-conflict` naming both, and keeps its last desired state. A vehicle of another type matched by a selector is not a member and is shown with `type-mismatch`. Assigning a release of another type to a fleet is refused with `type-mismatch`.

A vehicle's desired state is its own override if it has one, else its fleet's release, else its type's default release. Config file contents may refer to the vehicle's labels (`{{ .labels.region }}`); a reference to a label the vehicle does not have leaves the previous desired state in force and shows the vehicle with `render-error` naming the label.

### Flow: Delivering desired state and updating on demand

From the operator's change to the vehicle starting to apply it.

When a vehicle's desired state changes (a release assigned to its fleet, an override set), the fleet service sends that vehicle a nudge; the QM agent fetches the desired state, compares it with its inventory and starts applying the difference within 10 s. A vehicle that was offline reconciles when it reconnects, and every vehicle also reconciles every 15 min without a nudge.

`otactl vehicle update <vin> --now` and `otactl fleet update <fleet> --now` (and the dashboard) send a nudge with a time-to-live, default 300 s, at most 86400 s. The command lists each vehicle as `Acknowledged` or `Expired`; an expired nudge changes nothing, since the vehicle reconciles on reconnect anyway. With `--force`, changes that need no restart or reboot skip safe-mode approval; changes that do still wait, and the command lists them as `AwaitingApproval`.

When an app's new revision needs a higher OS version than the booted one, the app waits in `Blocked`, reason `os-too-old`, and is applied after the OS update. Other app and OS changes in the same desired state proceed independently.

Failures: a desired state the vehicle cannot parse is not applied and is reported as `Failed`, reason `invalid-desired-state`. A nudge for a VIN the fleet service does not know is refused with `unknown-vehicle`.

### Flow: Updating apps in QM

The QM agent brings each app in QM to the revision its desired state names. An app's revision is its image together with its config.

A change to an app's image or to any of its config files makes a new revision. A platform-bound app's image comes from the OS image and changes only with it; its config can change on its own. An independent app's image is pulled into QM's storage. The agent keeps the running revision and the one before it.

An image change always restarts the app. A config change is activated as its activation mode says: `restart` restarts the app; `reload` writes the files in place and tells the app to reload; `none` writes the files. `restart` is disruptive; `reload` and `none` are not.

After activation, the app must be running, and healthy where it defines a health check, within 120 s. Then its state is `Updated` and the inventory shows the new revision.

When the new revision is not healthy within 120 s, the agent returns to the previous revision and reports `RolledBack`, reason `health-check-failed`, with the failed revision. When the previous revision is not healthy either, a platform-bound or independent app returns to the image and config baked into the OS image and a feature-on-demand app is stopped; the app is reported `Failed`. A revision that failed is not tried again until the desired state changes.

Failures: an image that cannot be pulled (registry unreachable, digest not found) is retried 3 times with back-off, then reported `Failed`, reason `pull-failed`; the running revision is untouched.

An independent app that leaves the desired state is stopped, and its unit, config, image and data are deleted; it disappears from the inventory.

### Flow: Updating the OS image

The host agent stages, activates and, when needed, rolls back the bootc OS image, at the QM agent's request.

When the desired OS image digest differs from the booted one, the QM agent asks the host agent to stage it. The host agent checks that the image is named by digest and that its `vehicle.type` label matches the booted image's, downloads and stages it, and reports `ReadyToActivate`. The booted image is untouched until activation.

Activation reboots into the staged image; a reboot is disruptive. After the reboot, the host agent checks within 300 s that QM is running, that the QM agent is connected to it, and that every platform-bound app is healthy. When all pass, the state is `Updated` and the previous image stays available as the rollback image.

When the new image fails to boot 3 times, the bootloader boots the previous image and the host agent reports `RolledBack`, reason `boot-failed`. When the post-boot check fails, the host agent rolls back and reboots, and reports `RolledBack`, reason `health-check-failed`, with the checks that failed. Neither depends on QM or on the cloud. A digest that was rolled back is not staged again until the desired state changes.

The host agent refuses, and stages nothing: an image of another vehicle type (`type-mismatch`), an image named by tag (`not-pinned`). An image that cannot be downloaded is retried 3 times with back-off, then reported `Failed`, reason `pull-failed`.

Constraint: OS update and automatic rollback work on QEMU through Jumpstarter and on the TI SK-AM69 (U-Boot).

### Flow: Update modes and approval

Whether a staged change is activated at once or waits for approval.

In automatic mode, a change is activated as soon as it is staged.

In safe mode, a non-disruptive change is activated at once. A disruptive change (an app restart, a reboot) waits in `AwaitingApproval` until both the operator and the vehicle-state service approve it, in either order; it is activated within 10 s of the second approval.

The operator approves or denies a pending change with `otactl approval approve|deny <vin> <change>` or the dashboard. A denied change stays staged, in state `Denied`, and is not activated until approved again or until the desired state changes. An approval holds until the vehicle activates the change or the change leaves the desired state; it does not expire.

The vehicle-state service (new, on the host, simulated) approves when the vehicle is parked, the ignition is off and the battery is above 50 %. It is checked when the change is staged and again whenever the vehicle state changes. While a condition fails, the change waits with reason `vehicle-state:<condition>`. The demo sets the state on the target with `vehicle-state set parked=true ignition=off battery=80 trailer=connected`.

Failures: while the vehicle-state service is unreachable, a disruptive change waits with reason `vehicle-state-unavailable`; it is never treated as approved.

### Flow: Features on demand

Apps the vehicle does not have yet, installed when the operator, an entitlement or an in-vehicle signal calls for them.

A release lists the features available to its vehicle type. A feature reaches a vehicle's desired state when the operator adds it to the fleet or the vehicle, or when the vehicle holds an entitlement for it (`otactl entitlement grant <vin> <feature> [--until <date>]`, a simulated purchase). Installing and starting a feature is not disruptive.

A feature that the fleet marks `prestage` and that the vehicle is entitled to is downloaded and installed but not started, and shown as `Staged`.

A feature may name an in-vehicle signal (`trailer=connected`). When the signal turns on and the feature is staged, the QM agent starts it within 10 s, also without a cloud connection, and reports it on its next connection. When the feature is not staged, the QM agent asks the fleet service; with an entitlement the feature is added to the vehicle's desired state and installed as usual, without one the request is refused and the feature is shown `NotEntitled`. When the signal turns off, the feature is stopped and stays `Staged`.

When an entitlement expires or the operator removes a feature, the feature is stopped, and its unit, config, image and data are deleted within one reconcile. Stopping a running feature is disruptive, so in safe mode its removal waits for both approvals; a feature that is only staged is removed at once.

### Flow: Deploying the cloud side on OpenShift

How the operator brings up and keeps the cloud side running.

The operator runs `oc apply -k` on the repository's Kustomize manifests (new) for a namespace. The fleet service and the Zenoh router start and report ready within 120 s; `otactl` reaches the fleet service's operator API through a route, and vehicles reach the Zenoh router through a passthrough route over TLS. Each later part of this PRD (dashboard, simulated vehicles) adds itself to the same manifests. The images are built by the repository's Tekton setup and pulled from `ghcr.io/rhadp-examples`.

The fleet service's state (vehicle types, fleets, releases, vehicles, enrollments, entitlements, the last inventory of each vehicle, and the key that signs vehicle certificates) survives a restart or redeployment of its pod. Losing it would orphan every enrolled vehicle.

Constraint: every cloud component runs under OpenShift's default `restricted-v2` security context: an arbitrary non-root user, no added capabilities, no host access.

Failures: an image that cannot be pulled leaves its pod in `ImagePullBackOff` and the rest running; a component that fails its readiness probe gets no traffic from its route; applying the manifests again changes only what differs and keeps the fleet service's state.

### Dashboard and operator CLI

Everything the operator does and sees, in a web dashboard on OpenShift and in `otactl` (new).

Constraint: the dashboard is built from the agent-fox-dev/webui-design-system template, copied into this repository: its design system, application frame and components, with its container target only. The template's Cloudflare target and Google sign-in are removed.

The dashboard lists vehicles (VIN, type, fleet, online or offline, OS version, update state, simulated or real), shows a vehicle's full inventory beside its desired state, and lists vehicle types, fleets, releases, pending enrollments, pending approvals and entitlements. A change on a vehicle appears within 5 s of its report reaching the fleet service.

From the dashboard the operator approves or denies enrollments and changes, assigns releases to fleets, sets vehicle overrides and a fleet's mode, sends "update now" (with or without force), and grants or revokes entitlements. Every action is also an `otactl` command, which prints the result and exits non-zero with the refusal's reason when the fleet service refuses. `otactl` does not ask the operator to log in.

Opening the dashboard without an OpenShift session redirects to the cluster's login through OpenShift's OAuth proxy; after login the operator lands on the vehicle list. Any user who can log in to the cluster may operate. When the cluster's OAuth server is unreachable, the proxy shows its error page and no dashboard page is served. The health probes reach `/healthz` directly, without a login.

The dashboard ships as a container image, deployed with the same Kustomize manifests behind the OAuth proxy and a TLS route, with its liveness and readiness probes on `/healthz`.

### Simulated vehicles

Vehicles without AutoSD hardware, so fleets in the demo look like fleets.

A simulated vehicle runs the QM agent's update logic against a simulated host and QM (no real bootc, no reboot, no containers), in a container on OpenShift. It enrolls, reports inventory, follows desired state and approvals, and goes through the same states as a real vehicle, with an OS update taking a configurable time in place of a reboot. The operator starts up to 200 at once with a vehicle type, labels and a VIN prefix. The dashboard marks them simulated.

A simulated vehicle can be told to fail a download, an app health check or an OS boot, so rollback and failure reporting can be shown on many vehicles at once.

### Constraint: The boundary between QM, the host and the cloud

Constraint: what may talk to what.

Constraint: all OTA messages, in the vehicle and between vehicle and cloud, are uProtocol messages over Zenoh. The agents are written in Rust.

Constraint: the QM agent is the only part of the vehicle with a connection to the cloud. Its cloud connection and its connection to the host agent are separate, and nothing it receives from the cloud is passed to the host agent unchecked.

The host agent accepts requests only over the local socket shared with QM, accepts only its own operations (status, stage, activate, rollback), and checks digest pinning and vehicle type itself, whatever the QM agent asked. Any other request is refused and changes nothing.

In the cloud, a vehicle's certificate lets it send and receive only under its own VIN. A message a vehicle sends under another VIN is dropped and logged by the cloud router.

## Design Decisions

1. **Which transport carries OTA messages?** uProtocol over Zenoh, inside the vehicle (a local socket shared into QM) and to the cloud. No SOME/IP, no MQTT. Why: The pattern recurring across Eclipse SDV projects; over Zenoh, uProtocol keeps all its message attributes.
2. **In which language are the agents written?** Rust. Why: up-rust, up-transport-zenoh and Zenoh are Rust, as is number-station.
3. **Custom fleet service or flightctl?** A custom fleet service whose data model follows flightctl's, so a later move to flightctl or Red Hat Edge Manager stays possible. Why: Keeps the protocol in our hands now without closing off the product story.
4. **Where does the cloud side run?** On the OpenShift cluster that runs the Tekton pipelines. Why: It exists and already hosts the build side.
5. **How does a vehicle get its identity?** Enrollment: the agent generates a key and requests a certificate with its VIN; an operator approves. Why: Identity cannot be baked into an image every vehicle of a type shares.
6. **Can a fleet mix vehicle types?** No: one vehicle type per fleet. Desired state is the vehicle override, else the fleet's release, else the type's default; config is templated from vehicle labels. Why: A fleet then targets exactly one release.
7. **Which kinds of app does QM run?** Platform-bound (baked into the OS image), independent (pulled) and feature-on-demand (installed when called for). Why: Keeps a tested baseline in the image while allowing app updates and new features without an OS update.
8. **What does safe mode gate?** Only disruptive changes (app restart, reboot); non-disruptive ones apply at once. Why: Realistic, and nothing that does not interrupt the vehicle needs to wait.
9. **Who approves in safe mode?** Both the vehicle-state service and the operator, in either order. Why: The operator releases, the vehicle decides when it is safe; neither alone can reboot a moving vehicle.
10. **May "update now" bypass approval?** Only with force, and only for changes that need no restart or reboot. Why: The cloud must never be able to reboot a vehicle the vehicle has not cleared.
11. **Which targets must OS rollback work on?** QEMU via Jumpstarter and the TI SK-AM69; the SA8775P follows later. Why: QEMU is what CI uses; the SK-AM69 is the first board.
12. **What happens when an app's new and previous revisions both fail?** Return to the image and config baked into the OS image; a feature-on-demand app, which has none, is stopped. Why: The baked revision is the tested baseline and is always on the vehicle.
13. **What triggers a feature on demand?** The operator, an entitlement (a simulated purchase) or an in-vehicle signal such as a trailer being connected; a signal activates a pre-staged feature locally and otherwise asks the cloud. Why: Shows both the commercial and the situational case, and works offline when pre-staged.
14. **What happens when the signal turns off?** The feature stops and stays installed. Why: It is needed again the next time the trailer is connected.
15. **What happens when a feature is removed?** It is stopped, and its unit, config, image and data are deleted. Why: An expired entitlement leaves nothing behind.
16. **How many vehicles does the demo show?** A few real AutoSD instances and many simulated vehicles. Why: Fleets need numbers that real hardware cannot provide.
17. **Who creates releases?** The operator, with `otactl release create <file>`; a Tekton task may run the same command after a build, but publishing from CI is not required in this PRD. Why: Operators control what is released; CI publishing can come later through the same command.
18. **Must images be signed in this PRD, and who signs them?** No: no image is signed or verified in this PRD; the vehicle relies on digest pinning and the vehicle-type check. Why: Keeps the first version small; no pipeline signs images today.
19. **Where is the update mode set?** Per fleet, with a per-vehicle override. Why: Fleets set the policy; a single vehicle, such as a demo car, can differ.
20. **Where does a real vehicle's VIN come from?** The host's machine id; no provisioning step. Why: Unique per instance without any flashing step; a reflash makes a new vehicle.
21. **Are the timings right?** Inventory every 60 s and offline after 180 s; reconcile within 10 s of a nudge and every 15 min; nudge time-to-live 300 s by default, 86400 s at most; app health within 120 s; OS post-boot check within 300 s; 3 boot attempts; 3 download attempts. Why: Fast enough for a live demo, slow enough not to flood the fleet service with 200 simulated vehicles.
22. **How long does an operator approval hold?** Until the vehicle activates the change or its desired state changes; it does not expire on its own. Why: The vehicle decides when; the operator's release of the change should not run out while the vehicle is driving.
23. **Does removing a feature wait for approval in safe mode?** Yes: stopping a running feature is disruptive, so its removal waits for both approvals; a feature that is only staged is removed at once. Why: Stopping a running app is disruptive like any restart.
24. **How do operators log in to the dashboard and `otactl`?** The dashboard sits behind OpenShift's OAuth proxy, so any cluster user logs in with the cluster's login; `otactl` and the operator API stay open on the cluster. Why: The design-system template brings its own sign-in; the cluster's login fits OpenShift without a Google project.
25. **How long is a vehicle certificate valid, and is renewal in scope?** 365 days; renewal and revocation are out of scope. Why: Outlasts any demo; renewal adds nothing to the update story.
26. **How many simulated vehicles must run at once?** Up to 200. Why: Enough for fleets to look like fleets, light enough for the cluster.
27. **What is the operator CLI called?** `otactl`. Why: Short and says what it does.
28. **Which UI framework does the dashboard use?** The agent-fox-dev/webui-design-system template, copied into the repository, container target only, its sign-in replaced by the OAuth proxy. Why: One look and feel shared with the other agent-fox web UIs.
29. **How is the cloud side deployed on OpenShift?** Kustomize manifests in the repository, applied with `oc apply -k`; images built by the existing Tekton setup. Why: Plain manifests, no extra tooling beyond `oc`.

## Sequencing

1. **ota_foundation**: The host and QM agents, the fleet service and `otactl`, with enrollment, inventory, the fleet model and reconcile, deployed on OpenShift; the boundary rules from the start.
2. **qm_app_updates**: Image and config revisions, activation, health and rollback. After: ota_foundation.
3. **os_image_updates**: Staging, activation, post-boot check and rollback on QEMU and the SK-AM69. After: ota_foundation.
4. **safe_mode_approval**: The two modes, the vehicle-state service and operator approval. After: qm_app_updates, os_image_updates.
5. **features_on_demand**: Entitlements, pre-staging, signal activation and removal. After: qm_app_updates, safe_mode_approval.
6. **fleet_dashboard**: The web dashboard, built from the webui-design-system template behind OpenShift's OAuth proxy, and the simulated fleet. After: features_on_demand.

## Dependencies

- The OpenShift cluster that runs the Tekton pipelines: hosts the fleet service with a persistent volume, the cloud Zenoh router (reachable from vehicles over TLS through a passthrough route), the dashboard behind the cluster's OAuth, and the simulated vehicles.
- The registry `ghcr.io/rhadp-examples`: holds the OS and app images the releases name.
- The image pipelines (`.tekton/pr-build-qm.yaml`, `.tekton/pr-build-noqm.yaml`, `.tekton/pr-build-number-station.yaml`): build the images releases name, and gain the `vehicle.type` label on the OS images.
- Jumpstarter with the QEMU exporters, and a TI SK-AM69 exporter: run the real vehicles and the rollback tests.
- AutoSD's bootc, QM (`qmc`) and podman: the OS update, rollback and nested-container behaviour rests on them. Boot counting with automatic fallback on AutoSD bootc, for QEMU and for U-Boot on the SK-AM69, is not yet confirmed and is the first risk to prove.
- agent-fox-dev/webui-design-system: the template the dashboard is copied from; later changes to it are not picked up automatically.

## Verified External API

### up-transport-zenoh 0.9.1

`UPTransportZenoh::builder<U: Into<String>>(local_authority: U) -> Result<UPTransportZenohBuilder<InitialBuilderState>, UStatus>`, refusing an empty or `*` authority (the VIN is the authority); then `with_config`, `with_config_path` or `with_session`, and `build()`; `impl UTransport for UPTransportZenoh`. Depends on up-rust ^0.9 and zenoh ^1.9.0. Read in the crate source, `src/lib.rs` and `src/utransport.rs`.

Status: **verified**

### zenoh 1.10.2

The default features include `transport_unixsock-stream`, `transport_tls` and `transport_quic` (crates.io feature list). Access-control subjects in zenoh-config 1.10.2 can name `cert_common_names` and `interfaces` (`src/lib.rs`, line 184). The ACL rule syntax itself was not read.

Status: **verified**

### up-rust 0.9.0

UUri, UMessage, UAttributes (time-to-live, priority), RPC client and server. Signatures not read.

Status: **unverified**

### bootc CLI on AutoSD

`bootc status --json` (booted, staged, rollback), `bootc switch` / `bootc upgrade` (stage without applying), `bootc rollback`. Not checked against the bootc version AutoSD ships.

Status: **unverified**

### Boot counting and automatic fallback on AutoSD bootc

Assumed: greenboot or bootloader boot counting falls back to the previous deployment after 3 failed boots, on QEMU and on U-Boot. Not found in anything read; to be proven first.

Status: **NOT FOUND**

### Podman quadlet `Notify=healthy` and health checks inside QM

Assumed to work in QM's nested podman. Not checked.

Status: **unverified**

### webui-design-system (main, pushed 2026-11-28)

Read from its `package.json`, `Dockerfile`, `README.md`, `AGENTS.md` and `docs/deployment.md`: Node.js >= 22, react ^19.3.1, vite ^8.3.6, tailwindcss ^4.3.5, hono ^4.13.17 with @hono/node-server ^1.19.0. The container runs `node dist/node/server/node.js` on port 8080 as user `node`, answers `GET /healthz` with `{"ok":true}`, and exits at start when `SESSION_SECRET` is unset; pages are protected unless listed in `PUBLIC_PAGES` (`src/server/pages.ts`). Whether it runs under an arbitrary user ID was not tried.

Status: **verified**

### OpenShift OAuth proxy

Assumed: the cluster's `oauth-proxy` image in front of the dashboard, with a service-account OAuth client. Its image and version on this cluster not checked.

Status: **unverified**

### Zenoh over a passthrough route

Assumed: a vehicle's Zenoh TLS connection, with its client certificate, passes through an OpenShift passthrough route by SNI. QUIC (UDP) cannot use routes. Not tried.

Status: **unverified**

## Glossary

- **host**: The AutoSD system outside QM, the safety partition; runs the host agent and the vehicle-state service.
- **QM partition**: The quality-managed partition: a container with its own systemd and podman, in which the apps run as nested containers.
- **host agent**: New. The OTA agent on the host: reports and changes the OS image (bootc) and reports QM's state, at the QM agent's request only.
- **QM agent**: New. The OTA agent in QM: the vehicle's only connection to the cloud; enrolls, reports inventory, and updates the apps in QM.
- **fleet service**: New. The cloud service that holds vehicle types, fleets, releases, entitlements and each vehicle's last inventory, and sends nudges.
- **vehicle-state service**: New. A simulated service on the host that holds the vehicle's state (parked, ignition, battery, trailer) and approves disruptive changes.
- **app revision**: An app's image together with its config files; a change to either is a new revision.
- **platform-bound app**: An app whose image is baked into the OS image and changes only with it.
- **independent app**: An app whose image is pulled into QM's storage and updated without an OS update.
- **feature on demand**: An app the vehicle gets only when the operator, an entitlement or an in-vehicle signal calls for it.
- **baked image**: The image and config of an app as built into the OS image; the fallback when an app's newer revisions fail.
- **release**: An immutable set of an OS image digest and app revisions for one vehicle type.
- **desired state**: What a vehicle should run: its override, else its fleet's release, else its type's default release, with config templated from its labels.
- **disruptive change**: A change that restarts an app or reboots the vehicle; in safe mode it waits for approval.
- **nudge**: A message from the fleet service telling a vehicle to reconcile now; it carries a time-to-live and holds no state, so losing one loses nothing.
- **VIN**: The vehicle's unique identity, the host's machine id (a simulated vehicle's is its VIN prefix and a number): the common name of its certificate and the authority of its uProtocol addresses.

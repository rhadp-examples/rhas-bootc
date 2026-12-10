---
spec_id: "01"
spec_name: "ota_foundation"
title: "Enroll AutoSD vehicles, report their inventory and deliver their desired state"
status: "draft"
created_at: "2026-12-10T16:00:00Z"
intent_hash: null
schema_version: 3
source: ".specs/prd/01-ota-updates.prd.json"
---

# Enroll AutoSD vehicles, report their inventory and deliver their desired state

## Intent

Demonstrate over-the-air updates for bootc-based AutoSD vehicles with a QM partition: each vehicle reports what it runs, a cloud fleet service decides what it should run per vehicle type, fleet and vehicle, and agents in the safety partition and in QM bring the OS image, the nested app containers and their configuration to that state, either automatically or only once the vehicle and an operator approve, and return to the last working state on their own when an update fails.

## Goals

- For every enrolled vehicle, the dashboard and `otactl vehicle show <vin>` show the booted, staged and rollback OS image digests and versions and, for every app in QM, its class, revision, image digest and health, no later than 60 s after any of them changes on the vehicle.
- An operator's "update now" reaches an online vehicle and starts its reconcile within 10 s.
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
- The part `qm_app_updates` of the same PRD (Image and config revisions, activation, health and rollback.) It is package 02.
- The part `os_image_updates` of the same PRD (Staging, activation, post-boot check and rollback on QEMU and the SK-AM69.) It is package 03.
- The part `safe_mode_approval` of the same PRD (The two modes, the vehicle-state service and operator approval.) It is package 04.
- The part `features_on_demand` of the same PRD (Entitlements, pre-staging, signal activation and removal.) It is package 05.
- The part `fleet_dashboard` of the same PRD (The web dashboard, built from the webui-design-system template behind OpenShift's OAuth proxy, and the simulated fleet.) It is package 06.

## Background

- The repository builds two AutoSD bootc images with `caib` from templated manifests: `manifests/bootc-qm.tmpl.yml` runs the number-station app inside the QM partition, `manifests/bootc-noqm.tmpl.yml` runs it on the host. In both, the app's image is baked into the OS image (`qm.content.container_images` or `content.container_images`), its tag set at build time from the image's `org.opencontainers.image.revision` label by the `inventory` target of the `Makefile` and `gomplate`. Changing the app today means building and installing a new OS image; nothing on the vehicle checks for, downloads or reports updates.
- number-station (`src/number-station`) is a Rust app started by the quadlet `number-station.container`. It reads its TOML config once at startup from `NUMBER_STATION_CONFIG`, default `/etc/number-station/number-station.toml` inside the image, so a config change takes effect only on restart. It is the app the demo updates.
- QM is a container started by `qmc` with `crun`, with its own systemd and podman; the apps in it are nested containers, invisible to host podman. Its writable state lives under `/var/qm` and survives an OS rollback; its root filesystem is part of the OS image. The README describes inspecting it with `nsenter`.
- Tekton pipelines run by Pipelines as Code on an OpenShift cluster build the images and boot them on QEMU through Jumpstarter (`.tekton/pr-build-qm.yaml`, `tests/boot_test.py`). No tracked pipeline signs the images today.
- Two projects shaped the design. flightctl's device spec and status, fleets with label selectors and templates, and its update states are the model for the fleet service. shetze/auto-apps shows how a host service and a QM service share a socket directory mounted into QM through `/etc/qmc.conf.d`, and how a privileged host helper accepts only an allowlist of operations from QM.
- agent-fox-dev/webui-design-system is a template to copy, not a package to depend on: a design system (Tailwind CSS v4, shadcn/ui components, light and dark following the system), an application frame with tabs, sample pages, a Hono server on Node.js 22 that serves the site and an API, and Google sign-in. Its container listens on 8080, answers `GET /healthz`, keeps no state, and needs `PUBLIC_ORIGIN` behind a proxy that ends TLS.

## Requirements

This package is part 1 of 6 of the PRD `.specs/prd/01-ota-updates.prd.json`: The host and QM agents, the fleet service and `otactl`, with enrollment, inventory, the fleet model and reconcile, deployed on OpenShift; the boundary rules from the start.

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

### Constraint: The boundary between QM, the host and the cloud

Constraint: what may talk to what.

Constraint: all OTA messages, in the vehicle and between vehicle and cloud, are uProtocol messages over Zenoh. The agents are written in Rust.

Constraint: the QM agent is the only part of the vehicle with a connection to the cloud. Its cloud connection and its connection to the host agent are separate, and nothing it receives from the cloud is passed to the host agent unchecked.

The host agent accepts requests only over the local socket shared with QM, accepts only its own operations (status, stage, activate, rollback), and checks digest pinning and vehicle type itself, whatever the QM agent asked. Any other request is refused and changes nothing.

In the cloud, a vehicle's certificate lets it send and receive only under its own VIN. A message a vehicle sends under another VIN is dropped and logged by the cloud router.

### Flow: Deploying the cloud side on OpenShift

How the operator brings up and keeps the cloud side running.

The operator runs `oc apply -k` on the repository's Kustomize manifests (new) for a namespace. The fleet service and the Zenoh router start and report ready within 120 s; `otactl` reaches the fleet service's operator API through a route, and vehicles reach the Zenoh router through a passthrough route over TLS. Each later part of this PRD (dashboard, simulated vehicles) adds itself to the same manifests. The images are built by the repository's Tekton setup and pulled from `ghcr.io/rhadp-examples`.

The fleet service's state (vehicle types, fleets, releases, vehicles, enrollments, entitlements, the last inventory of each vehicle, and the key that signs vehicle certificates) survives a restart or redeployment of its pod. Losing it would orphan every enrolled vehicle.

Constraint: every cloud component runs under OpenShift's default `restricted-v2` security context: an arbitrary non-root user, no added capabilities, no host access.

Failures: an image that cannot be pulled leaves its pod in `ImagePullBackOff` and the rest running; a component that fails its readiness probe gets no traffic from its route; applying the manifests again changes only what differs and keeps the fleet service's state.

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
30. **Where does the new code live?** A new Cargo workspace `src/ota/` beside `src/number-station`, with the crates `ota-proto` (message and state types), `ota-host-agent`, `ota-qm-agent`, `fleet-service`, `otactl` and `ota-e2e` (the end-to-end tests); later packages add crates to it. Why: The repository already builds Rust under `src/` with `--manifest-path`. (Decided while writing this package.)
31. **What are the test and lint commands?** New Makefile targets `ota-test` and `ota-lint`, and a new script `scripts/ota-evidence.sh` that runs the tests it is given and prints one JSON line per test; package 01 creates all three. Why: The repository defines no quality command yet, and the gate runs commands without a shell, so each must be one command. (Decided while writing this package.)
32. **How are the agents tested without a vehicle?** The agents reach `bootc`, `podman` and `systemctl` only by running those commands, so tests put shims on PATH; the behaviour on a real image is checked by Jumpstarter tests under `tests/`, like `tests/boot_test.py`, run with the new target `make ota-target-test` on a QEMU lease. Why: The local gate cannot boot an image; the Jumpstarter tests need a lease and are not part of `make ota-test`. (Decided while writing this package.)
33. **Which image carries the agents?** `bootc-qm` only. The vehicle type built from `bootc-noqm` exists in the fleet model and is exercised by simulated vehicles (package 06), not by a real image. Why: Without a QM partition there is no QM agent to run; the PRD names the type but no behaviour for it. (Decided while writing this package.)
34. **How does a vehicle without a certificate reach the fleet service?** With a bootstrap certificate shared by all vehicles and baked into the OS image, which the cloud router allows only on the enrollment address. Why: The PRD wants every OTA message on uProtocol over Zenoh, and the router wants a certificate from every client. (Decided while writing this package.)
35. **How does `otactl` talk to the fleet service?** Over the fleet service's operator API, HTTP with JSON, through its route; `otactl --server <url>` names it. Why: The PRD has `otactl` reach the operator API through a route, and the dashboard of package 06 uses the same API. (Decided while writing this package.)
36. **What does the QM agent do with a difference before packages 02 and 03 exist?** It reports it as a change in state `Pending` and leaves it there; packages 02 and 03 register the appliers that take it on. Why: The foundation must be testable on its own, and `Pending` is the state of a change nobody has started. (Decided while writing this package.)
37. **How quickly does a retry back off?** The delay doubles from 5 s up to the PRD's cap of 300 s. Why: The PRD gives only the cap. (Decided while writing this package.)
38. **Which refusals does the PRD not name?** `type-exists`, `release-exists`, `invalid-ttl`, `unknown-fleet`, `unsupported-operation` and `store-unavailable`. Why: Each is a failure a caller can run into, and a criterion needs a contract for it. (Decided while writing this package.)
39. **Where are entitlements stored and kept across restarts?** In the fleet service's store, added by package 05; this package's persistence covers what this package creates. Why: Entitlements do not exist before package 05. (Decided while writing this package.)

## Dependencies

- No earlier package.
- The OpenShift cluster that runs the Tekton pipelines, the registry `ghcr.io/rhadp-examples`, Jumpstarter with the QEMU exporters, and AutoSD's bootc, QM (`qmc`) and podman, as the PRD lists them.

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

---
spec_id: "06"
spec_name: "fleet_dashboard"
title: "Operate the fleet from a web dashboard and fill it with simulated vehicles"
status: "draft"
created_at: "2026-12-10T17:40:00Z"
intent_hash: null
schema_version: 3
source: ".specs/prd/01-ota-updates.prd.json"
---

# Operate the fleet from a web dashboard and fill it with simulated vehicles

## Intent

Demonstrate over-the-air updates for bootc-based AutoSD vehicles with a QM partition: each vehicle reports what it runs, a cloud fleet service decides what it should run per vehicle type, fleet and vehicle, and agents in the safety partition and in QM bring the OS image, the nested app containers and their configuration to that state, either automatically or only once the vehicle and an operator approve, and return to the last working state on their own when an update fails.

## Goals

- The demo runs with at least two vehicle types, three fleets, two real AutoSD instances and 50 simulated vehicles at once.
- `oc apply -k` on an empty OpenShift namespace brings up the whole cloud side (fleet service, Zenoh router, dashboard, simulated vehicles), and the dashboard opens after an OpenShift login.
- For every enrolled vehicle, the dashboard and `otactl vehicle show <vin>` show the booted, staged and rollback OS image digests and versions and, for every app in QM, its class, revision, image digest and health, no later than 60 s after any of them changes on the vehicle.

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
- The part `ota_foundation` of the same PRD (The host and QM agents, the fleet service and `otactl`, with enrollment, inventory, the fleet model and reconcile, deployed on OpenShift; the boundary rules from the start.) It is package 01.
- The part `qm_app_updates` of the same PRD (Image and config revisions, activation, health and rollback.) It is package 02.
- The part `os_image_updates` of the same PRD (Staging, activation, post-boot check and rollback on QEMU and the SK-AM69.) It is package 03.
- The part `safe_mode_approval` of the same PRD (The two modes, the vehicle-state service and operator approval.) It is package 04.
- The part `features_on_demand` of the same PRD (Entitlements, pre-staging, signal activation and removal.) It is package 05.

## Background

- The repository builds two AutoSD bootc images with `caib` from templated manifests: `manifests/bootc-qm.tmpl.yml` runs the number-station app inside the QM partition, `manifests/bootc-noqm.tmpl.yml` runs it on the host. In both, the app's image is baked into the OS image (`qm.content.container_images` or `content.container_images`), its tag set at build time from the image's `org.opencontainers.image.revision` label by the `inventory` target of the `Makefile` and `gomplate`. Changing the app today means building and installing a new OS image; nothing on the vehicle checks for, downloads or reports updates.
- number-station (`src/number-station`) is a Rust app started by the quadlet `number-station.container`. It reads its TOML config once at startup from `NUMBER_STATION_CONFIG`, default `/etc/number-station/number-station.toml` inside the image, so a config change takes effect only on restart. It is the app the demo updates.
- QM is a container started by `qmc` with `crun`, with its own systemd and podman; the apps in it are nested containers, invisible to host podman. Its writable state lives under `/var/qm` and survives an OS rollback; its root filesystem is part of the OS image. The README describes inspecting it with `nsenter`.
- Tekton pipelines run by Pipelines as Code on an OpenShift cluster build the images and boot them on QEMU through Jumpstarter (`.tekton/pr-build-qm.yaml`, `tests/boot_test.py`). No tracked pipeline signs the images today.
- Two projects shaped the design. flightctl's device spec and status, fleets with label selectors and templates, and its update states are the model for the fleet service. shetze/auto-apps shows how a host service and a QM service share a socket directory mounted into QM through `/etc/qmc.conf.d`, and how a privileged host helper accepts only an allowlist of operations from QM.
- agent-fox-dev/webui-design-system is a template to copy, not a package to depend on: a design system (Tailwind CSS v4, shadcn/ui components, light and dark following the system), an application frame with tabs, sample pages, a Hono server on Node.js 22 that serves the site and an API, and Google sign-in. Its container listens on 8080, answers `GET /healthz`, keeps no state, and needs `PUBLIC_ORIGIN` behind a proxy that ends TLS.

## Requirements

This package is part 6 of 6 of the PRD `.specs/prd/01-ota-updates.prd.json`: The web dashboard, built from the webui-design-system template behind OpenShift's OAuth proxy, and the simulated fleet.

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
34. **Where does the dashboard live and how does it get its data?** In `src/fleet-dashboard/`, copied from the template. The browser talks only to the dashboard's own server, which passes requests on to the fleet service's operator API inside the cluster. Why: The operator API stays off the public route of the dashboard, and the template already has a server for its API. (Decided while writing this package.)
35. **How is the dashboard tested?** With the template's own `npm test` (vitest): the server's endpoints against a stubbed fleet service, and the pages rendered in a DOM test environment. The login is tested on the cluster. Why: The template brings vitest and a server test; a browser is not available in the gate. (Decided while writing this package.)
36. **What happens when the cluster's OAuth server is unreachable?** Nothing of the dashboard is served: the proxy serves the dashboard only to a request it has authenticated, which is what the login check asserts. Why: The outage itself cannot be produced in a test; the property it rests on can. (Decided while writing this package.)
37. **How are simulated vehicles started and told to fail?** By the program `ota-sim` with `--count`, `--type`, `--label`, `--vin-prefix`, `--os-update-seconds` and `--fault download|health|boot[:<share>]`; on OpenShift it is one deployment whose arguments are in the manifests, 50 vehicles of type `bootc-noqm` by default. Why: The PRD says the operator starts them and tells them to fail, and names no command. (Decided while writing this package.)
38. **How does an operator approve 200 enrollment requests?** `otactl enrollment approve --prefix <vin prefix>`, and one click per request or per page in the dashboard. Why: Approving them one by one is not a demo. (Decided while writing this package.)
39. **What does a simulated vehicle do about the vehicle state?** It approves, unless started with `--parked false`. Why: Safe mode must be showable on a simulated fleet without a vehicle-state service per vehicle. (Decided while writing this package.)
40. **Which refusals does the PRD not name?** `fleet-service-unavailable`, `invalid-count`, `invalid-fault` and `missing-vin-prefix`. Why: A criterion needs a contract for each. (Decided while writing this package.)

## Dependencies

- Package 01 `ota_foundation` (draft): the fleet service's operator API, `otactl`, the Kustomize manifests in `deploy/ota` and the end-to-end harness.
- Package 04 `safe_mode_approval` (draft): pending approvals, modes and the activation gate the simulated vehicles run.
- Package 05 `features_on_demand` (draft): entitlements, which the dashboard lists, grants and revokes.
- agent-fox-dev/webui-design-system, the template the dashboard is copied from, and the OpenShift cluster with its OAuth.

## Verified External API

### webui-design-system (main, pushed 2026-11-28)

Read from its `package.json`, `Dockerfile`, `README.md`, `AGENTS.md` and `docs/deployment.md`: Node.js >= 22, react ^19.3.1, vite ^8.3.6, tailwindcss ^4.3.5, hono ^4.13.17 with @hono/node-server ^1.19.0. The container runs `node dist/node/server/node.js` on port 8080 as user `node`, answers `GET /healthz` with `{"ok":true}`, and exits at start when `SESSION_SECRET` is unset; pages are protected unless listed in `PUBLIC_PAGES` (`src/server/pages.ts`). Whether it runs under an arbitrary user ID was not tried.

Status: **verified**

### OpenShift OAuth proxy

Assumed: the cluster's `oauth-proxy` image in front of the dashboard, with a service-account OAuth client. Its image and version on this cluster not checked.

Status: **unverified**

### up-rust 0.9.0

UUri, UMessage, UAttributes (time-to-live, priority), RPC client and server. Signatures not read.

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

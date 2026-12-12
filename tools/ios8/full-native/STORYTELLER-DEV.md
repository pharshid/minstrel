# Storyteller on dev for the iOS 6 reader

## Windows deployment on 12 December 2026

Storyteller 2.14.23 runs natively on Windows. The live library, SQLite database, media tools, supervisor and iPad HTTPS gateway are under `%LOCALAPPDATA%\StorytellerMinstrelDev\native`. The operations guide in that directory covers startup, service health, backups, certificate renewal and rollback. Keep its private material on dev. The former WSL and Docker services are retired. Starting the old service can conflict with the live server and leave two different copies of the library.

1. Sign in to Windows on dev and keep the PC awake. The Startup shortcut starts Storyteller. Turn on Mobile Hotspot and join it from the paired iPad.
2. Keep the iPad on automatic DHCP. The gateway checks the selected tablet with Windows Mobile Hotspot for every new connection. A client IP change needs no adjustment to the reader. The server address stays `https://192.168.137.1:18443` on this hotspot.
3. Open **Library → Storyteller**. For interactive approval, enter the iPad’s code on dev at [the local device page](http://127.0.0.1:18080/device). Keep the code private. [The browser library](http://127.0.0.1:18080) and the iPad gateway use the same Windows server.
4. Tap a supported title to read online. Tap **Download** when you want to keep it. See [the reading guide](USER-GUIDE.md) for network, offline and position behavior.

For a service check, run the following in Windows PowerShell.

```powershell
Set-Location "$env:LOCALAPPDATA\StorytellerMinstrelDev\native"
python.exe -B ops\control.py status
```

Check that the supervisor is running, the service is healthy and the iPad listener is available. If Windows is healthy and the tablet cannot connect, check Mobile Hotspot, the selected device and certificate validity. Check certificate renewal before 7 June 2027. Do not disable HTTPS verification. The iPad passed the system trust check and the signed, read-only Moby Dick test in [0.39.1](MILESTONE-0.39.1.md).

<details>
<summary>Historical deployment and integration notes through 0.21</summary>

The following records describe the earlier Linux deployment. Use the Windows guidance above for current operation.


Recorded 9 December 2026 (Asia/Tehran). **Storyteller 2.14.23 is running and healthy on dev.** A controlled container restart preserved its initialized database, and a separate final check confirmed the deployed image, health, private port binding and resource limits. Initial administrator onboarding remains pending; no account or books were created.

This deployment supports the Minstrel modernization project. It does not add Storyteller authentication or synchronization to Minstrel 0.14. See the [client integration assessment](STORYTELLER-INTEGRATION.md), [native candidate report](MILESTONE-0.14.md) and [deployment evidence](tests/evidence/storyteller-dev-2.14.23.json).

## Running deployment

| Item | Value |
|---|---|
| Runtime | `dev` |
| Deployment directory | `/home/pharshid/workspace/storyteller-dev` |
| Compose service / container | `web` / `storyteller-dev` |
| Server release | `web-v2.14.23` |
| Exact official source commit | `deb8bbf4fcdcbb17fe05a19807da4b70304455ad` |
| Local image tag | `storyteller-local/web:2.14.23-deb8bbf4` |
| Actual image ID and local digest | `sha256:e39004105e7aa45739b6e9fb004d34b58786a36417019367d280d63162046f1c` |
| Image size | 2,918,584,428 bytes |
| Published address | `127.0.0.1:8001` on dev |
| Resource limits | 4 CPUs; 8 GiB memory; 10 GiB combined memory/swap |
| Restart policy | `unless-stopped` |
| Application processes | UID 1000, including Next.js and Readium |
| Persistent state | `data/`, directory mode 0700 |
| Instance authentication key | Compose file secret, `secrets/storyteller_secret_key`, mode 0600 |

The server is not exposed on the LAN or public internet. The private key value is absent from the reports and repository. Existing services and global DNS, proxy and Docker configuration were preserved.

## Access and create the administrator

On dev itself, open [initial setup](http://127.0.0.1:8001/init). The [health endpoint](http://127.0.0.1:8001/api/health) returned HTTP 200 with `status: healthy`.

From your computer, use the normal SSH host/IP or alias you already use for dev:

~~~sh
ssh -N -L 18001:127.0.0.1:8001 pharshid@DEV_SSH_HOST
~~~

`DEV_SSH_HOST` is a placeholder for your existing address, not a configured hostname. Keep that SSH session open, then visit [initial setup through the tunnel](http://127.0.0.1:18001/init).

The setup form requires an email address, full name, username and password. Enter those on the setup page. No administrator identity or credentials have been invented. The observed initialized database contains zero users. No account creation, sign-in or authenticated book operation has been claimed.

An iPad cannot reach dev through its own `127.0.0.1` address. Later device integration needs a deliberately configured private route to this server and transport acceptance on iOS 8.4.1.

## Operate the service

Always use the wrapper so that the reviewed local-image override is applied:

~~~sh
cd /home/pharshid/workspace/storyteller-dev
./storyteller.sh config --quiet
./storyteller.sh ps
./storyteller.sh logs --tail 100 web
curl --fail --silent --show-error http://127.0.0.1:8001/api/health
~~~

To stop, restart, or start/reconcile the existing instance:

~~~sh
./storyteller.sh stop web
./storyteller.sh start web
./storyteller.sh restart web
./storyteller.sh up -d --wait --wait-timeout 240
~~~

These are alternative maintenance actions; do not run all of them just to inspect the server. `storyteller.sh` combines `compose.yaml` with `compose.source.yaml`. The latter pins the actual local image by digest and sets `pull_policy: never`. The official image in the base Compose file is a retained upstream reference, not the running image.

The health check runs every 30 seconds and checks the initialized SQLite tables and internal Readium service. Logs rotate at 10 MiB with three retained files. A Docker/container restart was exercised; a full host reboot was not.

## What was verified

| Gate | Observed result |
|---|---|
| Packaged-file access | UID 1000 could read/traverse all 4,901 checked application nodes; zero failures. |
| Startup | Container reached healthy; `/api/health` returned HTTP 200 and `status: healthy`. |
| Initial setup | `/init` returned HTTP 200 and contained all four required account fields. |
| Authentication boundary | Anonymous `GET /api/v2/books` returned HTTP 401. |
| Process and configuration | Actual image pin, UID 1000 processes, loopback-only binding, resource limits and restart policy matched configuration. |
| Media tooling | Node 24.8.0 and FFmpeg 8.0 ran; the CPU Whisper CLI returned its help successfully. |
| Default speech model | The bundled tiny English model was present, 77,704,715 bytes. |
| Native alignment addon | The production Linux x64 addon loaded and computed Levenshtein distances 3 for kitten/sitting and 0 for identical text. |
| Database | SQLite initialized 36 tables and zero users. |
| Controlled restart | Container and HTTP health returned; database file and schema persisted; private data and secret modes remained intact. |
| Independent final check | A second check after the deployment worker's restart confirmed image identity, running/healthy state, HTTP health, port binding, limits and restart policy. |

The tooling and tiny alignment checks establish availability and basic execution. No real book was transcribed or aligned. No browser account workflow, authenticated API exchange, imported-book persistence, end-to-end Minstrel synchronization or physical iPad workflow was tested.

The historical `/api/openapi` address returned HTTP 404 on this exact release. It is not presented as a working API documentation link. The version-specific client contract is recorded in the source-reviewed integration assessment.

## Why this is a local source build

The official published image was identified and pinned as:

~~~text
registry.gitlab.com/storyteller-platform/storyteller:web-v2.14.23@sha256:1ae16005572519f56abac2d65ab879d20115cd257fde7e89cf739ea82aed4de3
~~~

Two ordinary pulls failed on a required GitLab CDN layer with HTTP 403. The fallback built the exact official release source, without application-source changes, from pinned upstream image inputs. It retained FFmpeg, Readium, compiled workers, native alignment, CPU/legacy Whisper components and the default model. Five native/vendor Git LFS objects were verified against their committed hashes and sizes.

Build phases ran under bounded transient user services. All eight original phases passed in 25 minutes 19 seconds. The first image exposed a packaging permission issue: private checkout modes prevented UID 1000 from reading copied assets. A cached 14.55-second rebuild made bundled standalone artifacts readable/traversable and the entrypoint executable, without adding write access, changing ownership, or changing host data/secret permissions. Independent review passed and live acceptance used only the corrected image above. Both build services finished successfully and are inactive.

APT revisions and some package endpoint inputs remain time-dependent. This record does not claim a byte-identical official image or a reproducible server build. The separate Minstrel native candidate does have byte-for-byte reproduction evidence.

Exact build inputs, recipes, hashes, phase receipts and the superseded image receipt are retained under:

~~~text
/home/pharshid/workspace/storyteller-dev/build/BUILD.md
/home/pharshid/workspace/storyteller-dev/build/provenance.json
/home/pharshid/workspace/storyteller-dev/build/build-status.json
~~~

## Recovery

The deployment operations guide at `/home/pharshid/workspace/storyteller-dev/README.md` records backup and restore commands. A consistent backup must preserve the data and authentication key together, both Compose files, `storyteller.sh`, `VERSION.json`, and the local source-build provenance. Stop this service while archiving its SQLite state, use a private backup destination outside `data/`, and retain a rollback copy when restoring.

The running image was built locally. Preserve it with `docker image save` as documented, or rebuild it from the recorded inputs before restoring. Do not rely on pulling this local image from an upstream registry. After an image load or rebuild, verify the expected image identity, validate the Compose configuration and require healthy startup. Never run two instances against the same SQLite directory. A full backup/restore or host-reboot exercise has not been performed.

## Remaining Minstrel integration

The installed 0.14 app supports anonymous OPDS acquisition. The [0.15 candidate](MILESTONE-0.15.md) adds session-only Storyteller device authorization and authenticated same-origin OPDS acquisition, with offline native verification. Real-account login, trusted private HTTPS access, live acquisition, verified edition binding and progress synchronization remain separate acceptance or implementation work.

Storyteller 2.14.23 stores one shared location per account/book, while Minstrel keeps independent reading and listening anchors. The reviewed integration design preserves both local anchors and offers explicit publication/retrieval of a shared sentence. It requires verified publication identity and conflict handling; arbitrary rendered character offsets are not portable Storyteller locations. Installing this server does not resolve those client semantics.

## Primary references

- [Official self-hosting guide](https://storyteller-platform.dev/docs/installation/self-hosting/)
- [Official stable source](https://gitlab.com/storyteller-platform/storyteller/-/tree/web-v2.14.23)
- [Official image metadata](https://gitlab.com/api/v4/projects/67994333/registry/repositories/8429296/tags/web-v2.14.23)
- [Official OPDS guide](https://storyteller-platform.dev/docs/reading/opds/)
- [Version-specific client assessment](STORYTELLER-INTEGRATION.md)
- [Sanitized deployment evidence](tests/evidence/storyteller-dev-2.14.23.json)

## Private HTTPS gateway (0.16 session)

A dedicated, loopback-only Caddy gateway now serves the existing server at https://127.0.0.1:8443. Host TLS 1.2 with P-256/RSA-SHA256, certificate verification, server health, setup page and unauthenticated 401 checks passed. Windows localhost can reach both 8001 and 8443. The server still has zero users; automated setup did not create an account. Complete the normal setup screen at http://127.0.0.1:8001/init before enabling LAN access. The iPad's trust store and host firewall were not changed. See the [0.16 milestone](MILESTONE-0.16.md) and the separate deployment gateway/README.md.

## Windows access and onboarding update (0.17)

Use http://127.0.0.1:18080 on Windows. The dedicated loopback-only paced forwarding service resolves the observed large-response WSL transport stalls; setup HTML and all 23 referenced static assets passed Windows-side transfer checks. One administrator account now exists after the access fix. No credentials were obtained by the assistant. The original server and HTTPS gateway stay loopback-only; no iPad trust or LAN listener changes. See the [0.17 milestone](MILESTONE-0.17.md).

## Synthetic read-aloud import (0.18)

A supported configuration-file watch rule now watches only /data/minstrel-validation-library in reference mode. The Native Timed Plain Fixture is registered ALIGNED, 15,479 bytes, with matching server fingerprint and original bytes. The dedicated optional compose.validation-library.yaml overlay is included by storyteller.sh; a controlled server recreation and health check passed, and the original administrator remains. The iPad's isolated Wi-Fi diagnostic returned no IPv4 address. The HTTPS gateway and browser relay remain loopback-only; connect the iPad to a reachable private Wi-Fi network before setting up restricted TLS access. See the [0.18 milestone](MILESTONE-0.18.md).

## Restricted iPad HTTPS transport (0.19)

The iPad at 192.168.137.94 reached https://192.168.137.1:18443 through a single-source Windows hotspot relay, paced WSL loopback transport and a separate OpenSSL TLS compatibility bridge. The negotiated TLS 1.2 cipher was ECDHE-RSA-AES128-SHA256; TLS 1.1 rejected. The scoped development CA verification returned HTTP 200 on the physical iPad, while normal system trust returned -1202. A removable public-root-only profile was requested through the normal interactive install API; its installation is not confirmed. No silent install, firewall changes, global TLS policy change or main gateway modification. See the deployment gateway/ipad-access/README.md and [0.19 milestone](MILESTONE-0.19.md).

## 0.21 live acceptance

The [0.21 milestone](MILESTONE-0.21.md) records all eleven live assertions passing with the existing user-approved account and trusted private HTTPS endpoint. Independent server readback confirms one position row for Native Timed Plain Fixture, the accepted exact spoken-fragment locator and timestamp, and database integrity OK. The deliberately older proposal was rejected. The synthetic position was retained for evidence; no personal publication was changed. The isolated validation app was removed and the ordinary reader's database was preserved. Production pull/publish controls and secure session persistence remained outstanding at that milestone.

</details>

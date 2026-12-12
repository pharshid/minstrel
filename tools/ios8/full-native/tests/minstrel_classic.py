"""Launch only our bundled USB validation target via iOS 6 developer services."""
import asyncio
from pathlib import PurePosixPath

BUNDLE="local.dev.minstreltext.validation"
HEALTH_FLAG="--verify-storyteller-health=https://192.168.137.1:18443"

async def _exchange(service, request):
    packet=request.encode('ascii')
    await service.sendall(b'$'+packet+b'#'+('%02x'%(sum(packet)%256)).encode())
    if await service.recvall(1)!=b'+':
        raise RuntimeError("Developer service did not acknowledge launch request")
    if await service.recvall(1)!=b'$':
        raise RuntimeError("Unexpected launch response")
    data=bytearray()
    while len(data)<2048:
        part=await service.recvall(1)
        if part==b'#':break
        if not part:raise RuntimeError('Developer service ended unexpectedly')
        data.extend(part)
    else:raise RuntimeError("Oversized launch response")
    if int(await service.recvall(2),16)!=sum(data)%256:
        raise RuntimeError("Developer reply checksum mismatch")
    await service.sendall(b'+')
    if data!=b'OK':
        raise RuntimeError("Developer launch refused at "+request.split(',')[0][:12]+": "+data.decode("ascii","replace")[:200])

async def _launch(device, args):
    from pymobiledevice3.services.installation_proxy import InstallationProxyService
    if not device.paired or device.product_version.split(".")[:2]!=["6","1"]:
        raise ValueError("A paired iOS 6.1 test iPad is required")
    args=list(args)
    if args not in (["--minstrel-remote"],["--verify-online-fixture"],["--verify-online-live"],[HEALTH_FLAG]):
        raise ValueError("Unknown validation launch mode")
    async with InstallationProxyService(device) as ip:
        app=(await ip.get_apps(application_type="User",bundle_identifiers=[BUNDLE])).get(BUNDLE,{})
        if app.get("CFBundleIdentifier")!=BUNDLE or app.get("CFBundleExecutable")!="NativeText" or (
                app.get("CFBundleShortVersionString"),app.get("CFBundleVersion"))!=("0.39.1","41"):
            raise ValueError("Minstrel Checks is missing")
        root=PurePosixPath(app["Path"])
        if not root.is_absolute() or root.suffix!='.app' or '..' in root.parts:
            raise ValueError("Unexpected validation app location")
    service=await device.start_lockdown_service('com.apple.debugserver')
    try:
        # Apple's legacy remote protocol accepts the executable and arguments
        # as hex strings prefixed by decimal lengths. Detach after launch so the iPad owns the process.
        encoded=[s.encode("utf-8").hex() for s in [str(root/"NativeText"),*args]]
        await _exchange(service,"A"+",".join(f"{len(s)},{i},{s}" for i,s in enumerate(encoded)))
        await _exchange(service,"qLaunchSuccess")
        await _exchange(service,"D")
    finally:await service.close()

async def launch_checks(device,args):
    args=list(args)
    if args!=["--minstrel-remote"]:
        raise ValueError("Unknown validation launch mode")
    await asyncio.wait_for(_launch(device,args),20)

async def launch_storyteller_health(device):
    """Explicit, unauthenticated GET to the single development health endpoint."""
    await asyncio.wait_for(_launch(device,[HEALTH_FLAG]),20)


async def launch_online_live(device):
    """External read-only test. Requires device approval in Storyteller."""
    await asyncio.wait_for(_launch(device,["--verify-online-live"]),20)


async def launch_online_fixture(device):
    """Explicit synthetic Wi-Fi test. Never selected by the mailbox or test all."""
    await asyncio.wait_for(_launch(device,["--verify-online-fixture"]),20)

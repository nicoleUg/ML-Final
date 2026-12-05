"""Apply and verify native configuration on the generated Xcode project."""
import argparse
from pathlib import Path
import plistlib
import shutil

SUPPORT = Path(__file__).resolve().parent
LOCATION = "Tu ubicación permite consultar el clima en el punto exacto de la obra."
LOCAL_NETWORK = "Accede al servicio de resistencia de tu PC en la misma red Wi-Fi."
PRIVATE_IPV4 = ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16")


def configure(project):
    runner = project / "Runner"
    plist = runner / "Info.plist"
    with plist.open("rb") as source:
        info = plistlib.load(source)
    info.update(CFBundleDisplayName="Concreto en Obra",
                NSLocationWhenInUseUsageDescription=LOCATION,
                NSLocalNetworkUsageDescription=LOCAL_NETWORK)
    ats = info.setdefault("NSAppTransportSecurity", {})
    ats["NSAllowsLocalNetworking"] = True
    exceptions = ats.setdefault("NSExceptionDomains", {})
    for network in PRIVATE_IPV4:
        exceptions.setdefault(network, {})["NSExceptionAllowsInsecureHTTPLoads"] = True
    verify(info)
    with plist.open("wb") as target:
        plistlib.dump(info, target, sort_keys=False)
    shutil.copyfile(SUPPORT / "AppDelegate.swift", runner / "AppDelegate.swift")
    shutil.copytree(
        SUPPORT / "AppIcon.appiconset",
        runner / "Assets.xcassets" / "AppIcon.appiconset",
        dirs_exist_ok=True,
    )


def verify(info):
    ats = info.get("NSAppTransportSecurity", {})
    checks = (
        info.get("NSLocationWhenInUseUsageDescription") == LOCATION,
        info.get("NSLocalNetworkUsageDescription") == LOCAL_NETWORK,
        ats.get("NSAllowsLocalNetworking") is True,
        all(ats.get("NSExceptionDomains", {}).get(network, {}).get(
            "NSExceptionAllowsInsecureHTTPLoads") is True for network in PRIVATE_IPV4),
        not ats.get("NSAllowsArbitraryLoads"),
        not any(key.startswith("NSLocationAlways") for key in info),
        "location" not in info.get("UIBackgroundModes", []),
    )
    if not all(checks):
        raise SystemExit("La configuración de permisos iOS no coincide con lo esperado.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("path", type=Path)
    parser.add_argument("--verify", action="store_true")
    args = parser.parse_args()
    if args.verify:
        with args.path.open("rb") as source:
            verify(plistlib.load(source))
    else:
        configure(args.path)

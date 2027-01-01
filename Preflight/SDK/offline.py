"""Observe default routes throughout the synthetic probe. Never change host networking."""
from concurrent.futures import ThreadPoolExecutor, TimeoutError
import os
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parent


class OfflineUnconfirmed(RuntimeError):
    pass


def route(address):
    result = subprocess.run(["/usr/sbin/scutil", "-r", address], text=True, capture_output=True,
                            env={**os.environ, "LC_ALL": "C"}, timeout=5, check=True)
    return result.stdout.strip()


def require_offline():
    v4, v6 = route("0.0.0.0"), route("::")
    if (v4, v6) != ("Not Reachable", "Not Reachable"):
        raise OfflineUnconfirmed("Both IPv4 and IPv6 default routes must report Not Reachable")


def synthetic():
    subprocess.run([sys.executable, str(ROOT/"run.py")], check=True)


def verify():
    require_offline()
    checks = 1
    with ThreadPoolExecutor(max_workers=1) as executor:
        probe = executor.submit(synthetic)
        while not probe.done():
            try:
                probe.result(timeout=0.5)
            except TimeoutError:
                require_offline()
                checks += 1
        probe.result()
    require_offline()
    print(f"Both default routes unavailable at all {checks+1} observations. Synthetic run completed.")


if __name__ == "__main__":
    try:
        verify()
    except (OSError, OfflineUnconfirmed, subprocess.SubprocessError) as error:
        sys.exit(f"Offline evidence withheld. {error}")

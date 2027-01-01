"""Validate a sanitized report without starting capture or requesting permissions."""
from pathlib import Path
import re
import sys


def validate(output):
    lines = output.splitlines()
    if len(lines) != 7 or lines[:3] != [
        "Info.plist: OK",
        "mic and system probe built, ad hoc signature verified",
        "fixture armed, explicitly selected global tap",
    ] or lines[-2:] != ["fixture advanced after tap start", "live probe finished"]:
        raise ValueError("missing global fixture, incomplete cleanup or unexpected output")
    if not re.fullmatch(r"tap setup duration=[0-9]+(?:\.[0-9]+)? seconds", lines[3]):
        raise ValueError("missing setup timing")
    match = re.fullmatch(
        r"system callbacks=(\d+) firstBufferBytes=(\d+) nonzeroBuffers=(\d+) delivery=signal",
        lines[4],
    )
    if not match:
        raise ValueError("no signal")
    callbacks, total, nonzero = map(int, match.groups())
    if not 0 < nonzero <= callbacks or total < nonzero:
        raise ValueError("inconsistent counts")
    return callbacks, total, nonzero


if __name__ == "__main__":
    report = Path(sys.argv[1]).read_text()
    validate(report)
    print(report, end="")

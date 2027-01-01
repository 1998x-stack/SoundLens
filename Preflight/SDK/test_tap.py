import unittest
from Preflight.SDK.check_tap import validate

# Synthetic parser fixture only.
REPORT = """Info.plist: OK
mic and system probe built, ad hoc signature verified
fixture armed, explicitly selected global tap
tap setup duration=5.25 seconds
system callbacks=3 firstBufferBytes=128 nonzeroBuffers=2 delivery=signal
fixture advanced after tap start
live probe finished
"""


class TapReport(unittest.TestCase):
    def test_explicit_global_signal(self):
        self.assertEqual(validate(REPORT), (3, 128, 2))

    def test_reject_missing_silent_or_contaminated_reports(self):
        for old, new in [
            ("fixture advanced after tap start", ""),
            ("nonzeroBuffers=2", "nonzeroBuffers=4"),
            ("nonzeroBuffers=2", "nonzeroBuffers=0"),
            ("delivery=signal", "delivery=inconclusive"),
            ("global tap", "selected tap"),
            ("system callbacks", "mic callbacks"),
            ("live probe finished", "system FAIL expired fixture\nlive probe finished"),
            ("live probe finished", ""),
        ]:
            with self.subTest(old=old, new=new), self.assertRaises(ValueError):
                validate(REPORT.replace(old, new))

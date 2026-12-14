import unittest
from datetime import datetime, timedelta, timezone

import benchmark_pairs as pairs

BASE = datetime(2026, 12, 14, 17, 0, 0, tzinfo=timezone.utc)


def window(second, draws, fps=20.0, ms=50.0, cpu=5.0, busy=80):
    return {
        "ts": BASE + timedelta(seconds=second),
        "fps": fps,
        "ms": ms,
        "cpu": cpu,
        "draws": draws,
        "busy": busy,
        "present_p95": ms + 2,
        "present_p99": ms + 5,
    }


class ParseTextTest(unittest.TestCase):
    def test_reads_start_windows_and_present_percentiles(self):
        text = "\n".join(
            [
                "STRADOS        build v0.1.0, commit abcdef",
                "2026-12-14T17:00:00.250000Z  INFO larp_gpu::host: 23.1 fps, 43.3 ms/frame "
                "(5.5 ms preparing: copies 0.0 ms 0.0 MB; 0.0 ms on the GPU; "
                "0.0 ms copying back 0.0 MB), 8576 draws/frame; the card about 85% busy",
                "2026-12-14T17:00:05.250000Z  INFO larp_gpu::host: times between presents "
                "over 300 frames: shortest 36.2 ms, median 43.9, 95th percentile 46.9, "
                "99th 56.4, longest 80.1",
            ]
        )
        start, windows = pairs.parse_text(text)
        self.assertEqual(start, datetime(2026, 12, 14, 17, 0, 0, 250000, tzinfo=timezone.utc))
        self.assertEqual(len(windows), 1)
        self.assertEqual(windows[0]["fps"], 23.1)
        self.assertEqual(windows[0]["cpu"], 5.5)
        self.assertEqual(windows[0]["draws"], 8576)
        self.assertEqual(windows[0]["present_p95"], 46.9)
        self.assertEqual(windows[0]["present_p99"], 56.4)

    def test_ansi_sequences_do_not_hide_a_window(self):
        text = "\x1b[32m2026-12-14T17:00:00.000000Z  INFO x: 22.5 fps, 44.4 ms/frame "
        text += "(5.4 ms preparing: copies 0; 0; 0), 8946 draws/frame; the card about 84% busy\x1b[0m"
        start, windows = pairs.parse_text(text)
        self.assertIsNotNone(start)
        self.assertEqual(windows[0]["fps"], 22.5)
        self.assertEqual(windows[0]["draws"], 8946)


class SteadyTest(unittest.TestCase):
    def test_skips_warmup_and_drops_scene_under_the_floor(self):
        windows = [
            window(0, 1),
            window(10, 9000),
            window(35, 9000),
            window(41, 9000),
            window(42, 100),
        ]
        kept = pairs.steady(windows)
        self.assertEqual([w["ts"] for w in kept], [BASE + timedelta(seconds=41)])

    def test_a_run_that_never_reaches_the_world_has_no_steady_windows(self):
        windows = [window(0, 1), window(5, 11), window(10, 14)]
        self.assertEqual(pairs.steady(windows), [])


class SummariseTest(unittest.TestCase):
    def make_windows(self):
        # Five title windows, then 20 world windows 5 s apart. The world
        # appears at t=25, so the steady set starts at t=55.
        windows = [window(i * 5, 1, fps=60) for i in range(5)]
        for index in range(20):
            windows.append(window(25 + index * 5, 9000, fps=20 + index))
        return windows

    def test_measures_after_the_world_warmup(self):
        windows = self.make_windows()
        row = pairs.summarise("baseline-1", BASE, windows)
        self.assertIsNotNone(row)
        self.assertEqual(row["n"], 14)  # t=55..120
        self.assertEqual(row["median_fps"], 32.5)  # 26..39
        self.assertEqual(row["median_cpu"], 5)
        self.assertEqual(row["median_draws"], 9000)
        self.assertEqual(row["ready_s"], 25)

    def test_fewer_than_ten_steady_windows_is_invalid(self):
        windows = [window(0, 9000), window(5, 9000), window(40, 9000)]
        self.assertIsNone(pairs.summarise("short", BASE, windows))


if __name__ == "__main__":
    unittest.main()

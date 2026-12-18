"""Unit tests for check_linux_allocator_trace's strace parser."""

import importlib.util
import unittest
from pathlib import Path


_PATH = Path(__file__).with_name("check_linux_allocator_trace.py")
_SPEC = importlib.util.spec_from_file_location("linux_allocator_trace", _PATH)
assert _SPEC and _SPEC.loader
_MODULE = importlib.util.module_from_spec(_SPEC)
_SPEC.loader.exec_module(_MODULE)


class AllocatorTraceTests(unittest.TestCase):
    def test_tracks_arena_and_large_mapping_lifetimes(self):
        trace = """
123 mmap(NULL, 1048576, PROT_READ|PROT_WRITE, MAP_PRIVATE|MAP_ANONYMOUS, -1, 0) = 0x70000000
123 mmap(NULL, 4096, PROT_READ|PROT_WRITE, MAP_PRIVATE|MAP_ANONYMOUS, -1, 0) = 0x70010000
123 munmap(0x70010000, 4096) = 0
123 munmap(0x70000000, 1048576) = 0
"""
        result = _MODULE.parse_trace(trace)
        self.assertEqual(result["mmap_calls"], 2)
        self.assertEqual(result["munmap_calls"], 2)
        self.assertEqual(result["mapped_bytes"], 1052672)
        self.assertEqual(result["unmapped_bytes"], 1052672)
        self.assertEqual(result["outstanding_mappings"], 0)
        self.assertEqual(result["outstanding_bytes"], 0)
        self.assertEqual(result["mmap_size_classes"], {"4096": 1, "1048576": 1})


    def test_keeps_process_lifetime_arena_as_outstanding(self):
        trace = "mmap(NULL, 1048576, PROT_READ|PROT_WRITE, MAP_PRIVATE|MAP_ANONYMOUS, -1, 0) = 0x71000000\n"
        result = _MODULE.parse_trace(trace)
        self.assertEqual(result["outstanding_mappings"], 1)
        self.assertEqual(result["outstanding_bytes"], 1048576)


if __name__ == "__main__":
    unittest.main()

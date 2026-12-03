"""Run with any supported Python interpreter from the project root."""

from pathlib import Path
import sys
import threading
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'python' / 'tvbox'))
from main import SpiderHost, SpiderQueue


class SpiderQueueTest(unittest.TestCase):
    def test_playback_is_not_blocked_by_another_stations_detail(self):
        slow = threading.Event()
        release = threading.Event()
        played = threading.Event()

        def handle(request):
            if request['operation'] == 'detail':
                slow.set()
                release.wait(5)
            else:
                played.set()

        queue = SpiderQueue(handle)
        queue.start_interactive_workers(2)
        queue.put({'source': 'slow', 'operation': 'detail'})
        try:
            self.assertTrue(slow.wait(3))
            queue.put({'source': 'fast', 'operation': 'player'})
            self.assertTrue(played.wait(3))
        finally:
            release.set()

    def test_search_respects_default_and_required_page_parameters(self):
        class DefaultPage:
            def searchContent(self, key, quick, page=1):
                return {'page': page}

        class RequiredStringPage:
            def searchContent(self, key, quick, page: str):
                return {'page': page}

        host = SpiderHost('.')
        station = 'a' * 64
        request = {'source': station, 'operation': 'search', 'args': ['test', False]}
        host.instances[station] = DefaultPage()
        self.assertEqual(host.invoke(request), {'page': 1})
        host.instances[station] = RequiredStringPage()
        self.assertEqual(host.invoke(request), {'page': '1'})
        request['args'].append('3')
        self.assertEqual(host.invoke(request), {'page': '3'})

    def test_station_order_does_not_block_other_stations(self):
        first_started = threading.Event()
        release_first = threading.Event()
        second_station_finished = threading.Event()
        same_station_finished = threading.Event()
        threads = {}

        def handle(request):
            request_id = request['id']
            threads[request_id] = threading.current_thread().name
            if request_id == 1:
                first_started.set()
                release_first.wait(5)
            elif request_id == 2:
                same_station_finished.set()
            else:
                second_station_finished.set()

        queue = SpiderQueue(handle)
        queue.start_search_workers(2)
        threading.Thread(target=queue.run, name='fixture-main', daemon=True).start()
        queue.put({'id': 1, 'source': 'a', 'operation': 'search'})
        try:
            self.assertTrue(first_started.wait(3))
            queue.put({'id': 2, 'source': 'a', 'operation': 'player'})
            queue.put({'id': 3, 'source': 'b', 'operation': 'search'})
            self.assertTrue(second_station_finished.wait(3))
            self.assertFalse(same_station_finished.is_set())
        finally:
            release_first.set()
        self.assertTrue(same_station_finished.wait(3))
        self.assertEqual(threads[2], 'fixture-main')
        self.assertNotEqual(threads[1], 'fixture-main')


if __name__ == '__main__':
    unittest.main()

import json
import threading
import time
import unittest
import http.client
from http.server import ThreadingHTTPServer

import app


class AppTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        app.WORK_MS = 100
        cls.server = ThreadingHTTPServer(("127.0.0.1", 0), app.Handler)
        app._ready.set()
        cls.port = cls.server.server_address[1]
        threading.Thread(target=cls.server.serve_forever, daemon=True).start()

    @classmethod
    def tearDownClass(cls):
        cls.server.shutdown()

    def get(self, path):
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=5)
        conn.request("GET", path)
        r = conn.getresponse()
        body = r.read().decode()
        conn.close()
        return r.status, body

    def test_health_and_ready(self):
        self.assertEqual(self.get("/healthz")[0], 200)
        self.assertEqual(self.get("/readyz")[0], 200)

    def test_quote_burns_cpu_and_returns_json(self):
        t0 = time.process_time()
        status, body = self.get("/api/quote")
        self.assertEqual(status, 200)
        self.assertIn("quote", json.loads(body))
        self.assertGreaterEqual(time.process_time() - t0, 0.09)

    def test_metrics_has_custom_counter(self):
        self.get("/api/quote")
        _, body = self.get("/metrics")
        self.assertIn('quote_api_requests_total{path="/api/quote",status="200"}', body)
        self.assertIn("quote_api_request_duration_seconds_bucket", body)


if __name__ == "__main__":
    unittest.main()

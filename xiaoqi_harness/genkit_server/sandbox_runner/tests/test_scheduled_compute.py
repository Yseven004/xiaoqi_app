"""Private computation over the actual HTTP handler and docker-py attach protocol."""
import http.client
import json
import socket
import threading
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from unittest.mock import Mock, patch

import docker
import server


TOKEN = 'private-test-token-' + 'a' * 32
REQUEST = {'task_id': 'f3' * 32, 'code': 'print("仅限本次计算")'}


def frame(value):
    return b'\x01\0\0\0' + len(value).to_bytes(4, 'big') + value


class ScheduledComputeTests(unittest.TestCase):
    def listen(self, handler):
        http = ThreadingHTTPServer(('127.0.0.1', 0), handler)
        thread = threading.Thread(target=http.serve_forever, args=(.02,), daemon=True)
        thread.start()
        self.addCleanup(thread.join, 2)
        self.addCleanup(http.server_close)
        self.addCleanup(http.shutdown)
        return http.server_port

    def setUp(self):
        test = self
        self.config = {}
        self.requests = []
        self.response = frame('算'.encode()) + frame('完了\n'.encode())
        self.exit_code = 0
        self.fail_remove = False
        self.hold = False
        self.received = threading.Event()
        self.removed = threading.Event()
        self.release = threading.Event()
        self.inputs = []

        class DockerEngine(BaseHTTPRequestHandler):
            def log_message(self, *_):
                pass

            def reply(self, status, data=None):
                body = json.dumps(data).encode() if data is not None else b''
                self.send_response(status)
                self.send_header('Content-Length', str(len(body)))
                self.send_header('Content-Type', 'application/json')
                self.end_headers()
                self.wfile.write(body)

            def do_POST(self):
                test.requests.append(self.path)
                path = self.path.split('?')[0]
                if path.endswith('/containers/create'):
                    test.config = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
                    self.reply(201, {'Id': 'isolated', 'Warnings': []})
                elif path.endswith('/isolated/start'):
                    self.reply(204)
                elif path.endswith('/isolated/attach'):
                    self.connection.sendall(b'HTTP/1.1 101 UPGRADED\r\nConnection: Upgrade\r\nUpgrade: tcp\r\n\r\n')
                    self.connection.settimeout(3)
                    size = int.from_bytes(self.rfile.read(4), 'big')
                    test.inputs.append(self.rfile.read(size))
                    test.received.set()
                    if test.hold:
                        test.release.wait(3)
                    else:
                        self.connection.sendall(test.response)
                else:
                    self.reply(404)

            def do_GET(self):
                test.requests.append(self.path)
                if self.path.endswith('/json'):
                    self.reply(200, {
                        'Id': 'isolated', 'Config': test.config,
                        'State': {'Status': 'exited', 'Running': False, 'ExitCode': test.exit_code},
                    })
                else:
                    self.reply(404)

            def do_DELETE(self):
                test.requests.append(self.path)
                if test.fail_remove:
                    self.reply(500, {'message': 'private error text'})
                    return
                test.removed.set()
                self.reply(204)

        port = self.listen(DockerEngine)
        self.client = docker.DockerClient(base_url=f'http://127.0.0.1:{port}', version='1.45')
        self.addCleanup(self.client.close)
        self.journal = Mock()
        for name, value in {
            'RUNNER_TOKEN': TOKEN,
            '_slots': threading.BoundedSemaphore(1),
            '_get_client': Mock(return_value=self.client),
            '_executions': self.journal,
            '_scheduled_cleanup': set(),
        }.items():
            scope = patch.object(server, name, value)
            scope.start()
            self.addCleanup(scope.stop)
        self.port = self.listen(server.RunnerHandler)
        self.addCleanup(self.release.set)

    def post(self, data=REQUEST, token=TOKEN, *, disconnect=False):
        connection = http.client.HTTPConnection('127.0.0.1', self.port, timeout=5)
        try:
            connection.request('POST', '/v1/scheduled-compute',
                               data if isinstance(data, bytes) else json.dumps(data).encode(),
                               headers={'Authorization': 'Bearer ' + token, 'Content-Type': 'application/json'})
            if disconnect:
                self.assertTrue(self.received.wait(2))
                connection.sock.shutdown(socket.SHUT_RDWR)
                return
            response = connection.getresponse()
            self.assertEqual(response.getheader('Cache-Control'), 'no-store')
            return response.status, json.load(response)
        finally:
            connection.close()

    def test_private_stream_is_isolated_and_has_no_journal_workspace_or_logs(self):
        self.assertEqual(self.post(), (200, {'ok': True, 'stdout': '算完了\n'}))
        self.assertEqual(self.inputs, [REQUEST['code'].encode()])
        self.assertTrue(self.removed.is_set())
        self.assertEqual(self.journal.mock_calls, [])
        host = self.config['HostConfig']
        self.assertEqual(host['NetworkMode'], 'none')
        self.assertEqual(host['LogConfig']['Type'], 'none')
        self.assertTrue(host['ReadonlyRootfs'])
        self.assertFalse(host.get('Binds'))
        self.assertFalse(self.config.get('Volumes'))
        self.assertFalse(self.config.get('Env'))
        self.assertIn('python3', self.config['Cmd'])
        self.assertEqual(self.config['User'], '10001:10001')
        self.assertIn('ALL', host['CapDrop'])
        self.assertEqual(host['Memory'], host['MemorySwap'])
        self.assertIn('no-new-privileges:true', host['SecurityOpt'])
        self.assertNotIn('com.xiaoqi.task-id', self.config['Labels'])
        for secret in (TOKEN, REQUEST['code'], REQUEST['task_id']):
            self.assertNotIn(secret, json.dumps([self.config, self.requests], ensure_ascii=False))
        for endpoint in ('/archive', '/logs', '/volumes', '/networks'):
            self.assertFalse(any(endpoint in path for path in self.requests))

    def test_authentication_request_allowlist_and_shared_limit_precede_docker(self):
        self.assertEqual(self.post(token='bad')[0], 401)
        for invalid in [
            {}, [], {**REQUEST, 'task_id': '0' * 63}, {**REQUEST, 'task_id': 'g' * 64},
            {**REQUEST, 'code': ''}, {**REQUEST, 'code': 1}, {**REQUEST, 'code': '中' * 21846},
            json.dumps(REQUEST)[:-1].encode() + b',"code":"second"}',
            *({**REQUEST, name: []} for name in ('command', 'language', 'materials', 'skill_files',
                'authorized_domains', 'environment', 'execution_profile', 'execution_id', 'arguments')),
        ]:
            self.assertEqual(self.post(invalid)[0], 400)
        with server._slots:
            self.assertEqual(self.post()[0], 429)
        self.assertEqual(self.journal.mock_calls, [])
        self.assertEqual(self.requests, [])

    def test_no_output_truncation_or_partial_success(self):
        self.response = frame(b'a' * 65536)
        self.assertEqual(self.post({**REQUEST, 'code': 'a' * 65536}),
                         (200, {'ok': True, 'stdout': 'a' * 65536}))
        for invalid in [frame('中'.encode() * 21846), frame(b'broken')[:-1], frame(b'\xff'),
                        b'\x02' + frame(b'private error text')[1:], frame(b'a') + frame(b'b' * 65536)]:
            self.response = invalid
            self.removed.clear()
            self.assertEqual(self.post(), (422, {'ok': False, 'error': 'compute_failed'}))
            self.assertTrue(self.removed.is_set())
        self.exit_code = 1
        self.response = frame(b'private partial answer')
        self.assertEqual(self.post(), (422, {'ok': False, 'error': 'compute_failed'}))

    def test_disconnect_and_timeout_remove_while_attach_is_blocked(self):
        self.hold = True
        self.post(disconnect=True)
        self.assertTrue(self.removed.wait(2))
        self.assertTrue(server._slots.acquire(timeout=2))
        server._slots.release()
        self.removed.clear()
        with patch.object(server, 'SCHEDULED_SECONDS', .5):
            self.assertEqual(self.post(), (422, {'ok': False, 'error': 'compute_failed'}))
        self.assertTrue(self.removed.is_set())
        self.assertEqual(self.journal.mock_calls, [])

    def test_cleanup_failure_blocks_delivery_and_is_retried_by_opaque_name(self):
        self.fail_remove = True
        self.assertEqual(self.post(), (422, {'ok': False, 'error': 'compute_failed'}))
        self.assertEqual(len(server._scheduled_cleanup), 1)
        self.assertRegex(next(iter(server._scheduled_cleanup)), r'^xq-code-[0-9a-f]{32}$')
        self.assertEqual(self.post()[0], 503)
        self.assertEqual(len(self.inputs), 1)
        self.fail_remove = False
        self.assertTrue(server._retry_scheduled_cleanup(self.client))
        self.assertTrue(self.removed.is_set())
        self.assertFalse(server._scheduled_cleanup)


if __name__ == '__main__':
    unittest.main()

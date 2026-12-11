import unittest

from server_test_shards import SLOW, build_matrix


class ServerTestShardsTest(unittest.TestCase):
    def test_focused_keeps_every_selected_file_once(self):
        core = 'test/agent_runtime_test.dart'
        selected = [core, *SLOW.values(), core]
        matrix = build_matrix([*selected, 'test/other_test.dart'], selected)['include']
        self.assertCountEqual(
            [p for job in matrix for p in job['args'].split()[1:]], set(selected),
        )
        self.assertEqual([job['target'] for job in matrix].count('tests'), 1)
        self.assertEqual(len(matrix), 3)

    def test_full_and_deleted_selection_preserve_all_tracked_tests(self):
        all_tests = [*SLOW.values(), 'test/nested/new_test.dart']
        expected = build_matrix(all_tests)
        self.assertEqual(expected, build_matrix(all_tests, ['test/removed_test.dart']))
        self.assertCountEqual(
            [p for job in expected['include'] for p in job['args'].split()[1:]],
            all_tests,
        )

    def test_slow_only_still_runs_quality_once(self):
        matrix = build_matrix(SLOW.values())['include']
        self.assertEqual(len(matrix), 2)
        self.assertEqual([job['target'] for job in matrix].count('tests'), 1)

    def test_rejects_empty_or_unsafe_paths(self):
        for paths in ([], ['test/../elsewhere_test.dart'], ['test/x y_test.dart']):
            with self.subTest(paths=paths), self.assertRaises(ValueError):
                build_matrix(paths)


if __name__ == '__main__':
    unittest.main()

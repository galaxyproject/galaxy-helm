"""Check the shared/local store contract and supported configuration overrides."""

import unittest

from test_refdata import configurations, render


class CachedToolboxTests(unittest.TestCase):
    def test_defaults_use_published_cloud_and_shared_writable_store(self):
        documents = render()
        galaxy, _ = configurations(documents)
        self.assertIs(galaxy['use_cached_toolbox'], True)
        self.assertEqual(galaxy['tool_source_database_connection'], 'sqlite:////galaxy/server/database/tool_sources.sqlite')
        self.assertEqual(galaxy['tool_source_stores']['cvmfs_cloud'], {
            'external_store_directory': '/cvmfs/cloud.galaxyproject.org/config/tool_source_store',
            'read_only': True,
        })
        for doc in documents:
            if doc['kind'] != 'Deployment' or not doc['metadata']['name'].endswith(('web', 'job-0', 'workflow', 'celery', 'celery-beat')):
                continue
            containers = doc['spec']['template']['spec']['containers']
            self.assertTrue(any(c['image'].endswith(':26.2-auto') for c in containers))

    def test_paths_follow_configured_mounts(self):
        galaxy, _ = configurations(render({
            'persistence': {'mountPath': '/mnt/galaxy'},
            'cloudToolbox': {'source': 'archive'},
            'setupJob': {'downloadToolConfs': {'volume': {'mountPath': '/mnt/cloud/'}}},
        }))
        self.assertEqual(galaxy['tool_source_database_connection'], 'sqlite:////mnt/galaxy/tool_sources.sqlite')
        self.assertEqual(galaxy['tool_source_stores']['cvmfs_cloud']['external_store_directory'], '/mnt/cloud/config/tool_source_store')

    def test_custom_toolbox_does_not_require_an_unused_cloud_bundle(self):
        galaxy, jobs = configurations(render({'cloudToolbox': {'source': 'none'}}))
        self.assertIs(galaxy['use_cached_toolbox'], True)
        self.assertEqual(galaxy['tool_source_stores'], {})
        self.assertEqual(galaxy['tool_config_file'], '/galaxy/server/config/tool_conf.xml')
        claims = jobs['runners']['k8s']['k8s_persistent_volume_claims']
        self.assertNotIn('cvmfsclone', claims)
        self.assertNotIn('cloud.galaxyproject.org', claims)

    def test_eager_rollback_does_not_inject_published_store(self):
        galaxy, _ = configurations(render({'configs': {'galaxy.yml': {'galaxy': {'use_cached_toolbox': False}}}}))
        self.assertIs(galaxy['use_cached_toolbox'], False)
        self.assertEqual(galaxy['tool_source_stores'], {})

    def test_store_defaults_merge_with_explicit_overrides(self):
        galaxy, _ = configurations(render({'configs': {'galaxy.yml': {'galaxy': {
            'tool_source_database_connection': 'postgresql://example/source_store',
            'tool_source_stores': {
                'cvmfs_cloud': {'external_store_directory': '/other/store'},
                'another': {'connection': 'sqlite:////another.sqlite', 'read_only': True},
            },
        }}}}))
        self.assertEqual(galaxy['tool_source_database_connection'], 'postgresql://example/source_store')
        self.assertEqual(galaxy['tool_source_stores']['cvmfs_cloud'], {'external_store_directory': '/other/store', 'read_only': True})
        self.assertIn('another', galaxy['tool_source_stores'])

    def test_explicit_store_override_without_cloud_toolset_is_preserved(self):
        store = {'external_store_directory': '/custom/published', 'read_only': True}
        galaxy, _ = configurations(render({
            'cloudToolbox': {'source': 'none'},
            'configs': {'galaxy.yml': {'galaxy': {'tool_source_stores': {'custom': store}}}},
        }))
        self.assertEqual(galaxy['tool_source_stores'], {'custom': store})

    def test_secret_configs_preserve_native_boolean_types(self):
        galaxy, _ = configurations(render({'useSecretConfigs': True}))
        self.assertIs(galaxy['use_cached_toolbox'], True)
        self.assertIs(galaxy['tool_source_stores']['cvmfs_cloud']['read_only'], True)

if __name__ == '__main__':
    unittest.main()

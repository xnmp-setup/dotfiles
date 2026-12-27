#!/bin/sh
# Drives obsidian-open-new-tab against a fake `obsidian` and CLI socket.
# Run from anywhere: sh obsidian-open-new-tab_test.sh
exec python3 -B - "$(dirname "$(realpath "$0")")/executable_obsidian-open-new-tab" <<'PY'
import json, os, socket, subprocess, sys, tempfile, unittest
from pathlib import Path

SCRIPT = sys.argv.pop(1)
FAKE = '''#!{python}
import json, os, sys
with open(os.environ['LOG'], 'a') as log:
    log.write(json.dumps(sys.argv[1:]) + "\\n")
if 'eval' in sys.argv:
    print('installer is out of date')
    print(os.environ['EVAL_REPLY'])
'''


class OpenTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        self.bin = self.home / 'bin'
        self.bin.mkdir()
        self.note = self.home / 'a note.md'
        self.note.write_text('x')
        self.log = self.home / 'log'
        server = socket.socket(socket.AF_UNIX)
        self.addCleanup(server.close)
        server.bind(str(self.home / '.obsidian-cli.sock'))
        server.listen(50)

    def install(self, directory):
        directory.mkdir(parents=True, exist_ok=True)
        app = directory / 'obsidian'
        app.write_text(FAKE.format(python=sys.executable))
        app.chmod(0o755)

    def vaults(self, vaults):
        config = self.home / '.config/obsidian/obsidian.json'
        config.parent.mkdir(parents=True, exist_ok=True)
        config.write_text(vaults if isinstance(vaults, str) else json.dumps({'vaults': vaults}))

    def run_script(self, *arguments, reply='=> opened-externally'):
        self.log.write_text('')
        env = {'HOME': str(self.home), 'XDG_RUNTIME_DIR': str(self.home),
               'PATH': str(self.bin), 'LOG': str(self.log), 'EVAL_REPLY': reply}
        result = subprocess.run([sys.executable, SCRIPT, *map(str, arguments)],
                                env=env, capture_output=True, text=True, timeout=10)
        return result, [json.loads(line) for line in self.log.read_text().splitlines()]

    def test_not_installed(self):
        result, _ = self.run_script(self.note)
        self.assertEqual(result.returncode, 127)
        self.assertIn('not installed', result.stderr)

    def test_opens_externally_once_per_file(self):
        self.install(self.bin)
        result, calls = self.run_script(self.note, self.note.as_uri())
        self.assertEqual(result.returncode, 0)
        self.assertEqual([call[0] for call in calls], ['eval', 'eval'])
        self.assertTrue(all('a%20note.md' in call[1] for call in calls))

    def test_falls_back_to_a_tab(self):
        self.install(self.bin)
        _, calls = self.run_script(self.note, reply='Error: internals changed')
        self.assertEqual(calls[-1], ['open', f'path=file:{self.note}', 'newtab'])

    def test_local_install_preferred(self):
        self.install(self.home / '.local/opt/obsidian')
        result, calls = self.run_script(self.note)
        self.assertEqual((result.returncode, len(calls)), (0, 1))

    def test_uris_go_straight_to_the_app(self):
        self.install(self.bin)
        _, calls = self.run_script('obsidian://open?vault=x')
        self.assertEqual(calls, [['obsidian://open?vault=x']])

    def test_host_vault_is_sticky_while_open(self):
        self.install(self.bin)
        host = lambda: self.run_script(self.note)[1][0][0]
        self.vaults({'a': {'ts': 1}, 'b': {'ts': 2, 'open': True}})
        self.assertEqual(host(), 'vault=b')
        self.vaults({'a': {'ts': 3, 'open': True}, 'b': {'ts': 2, 'open': True}})
        self.assertEqual(host(), 'vault=b')
        self.vaults({'a': {'ts': 3, 'open': True}, 'b': {'ts': 2}})
        self.assertEqual(host(), 'vault=a')

    def test_malformed_config(self):
        self.install(self.bin)
        for text in ('', '[]', '{"vaults": []}', '{"vaults": {"a": null}}'):
            self.vaults(text)
            result, calls = self.run_script(self.note)
            self.assertEqual((result.returncode, calls[0][0]), (0, 'eval'), text)


unittest.main()
PY

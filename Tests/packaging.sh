#!/bin/bash
# Offline checks only. No installer, backend, launchd, network or app execution.
set -euo pipefail
cd "$(dirname "$0")/.."
for script in build.sh setup.sh make-dmg.sh; do bash -n "$script"; done
plutil -lint Info.plist Release.entitlements
python3 -B - <<'PY'
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
from tools.prepare_owntone import configure, prepare

template = '''general {
    uid = "@OWNTONE_USER@"
#\twebsocket_port = 3688
#\ttrusted_networks = { "lan" }
#\tbind_address = "::"
#\tstart_buffer_ms = 2250
}
library {
    port = 3689
    directories = { "/srv/music" }
#\tpipe_autostart = true
}
'''
with TemporaryDirectory() as directory:
    root = Path(directory)
    path = root / 'media'
    (root / 'owntone.conf.in').write_text(template)
    src = root / 'src'
    src.mkdir()
    (src / 'outputs').mkdir()
    (src / 'outputs/airplay.c').write_text('"AirPlay timing" "AirPlay control"')
    (src / 'outputs/raop.c').write_text('"RAOP timing" "RAOP control"')
    (src / 'misc.c').write_text('''  const char *bind_address = cfg_getstr(cfg_getsec(cfg, "general"), "bind_address");
  bool v6_enabled = cfg_getbool(cfg_getsec(cfg, "general"), "ipv6");
''')
    (src / 'ptpd.c').write_text('if (bind_address && strcmp(bind_address, "::") == 0)\n')
    (src / 'inputs').mkdir()
    pipe = src / 'inputs/pipe.c'
    # Simulate the synchronous OwnTone call chain. The source snapshots the
    # autostart flag during setup and uses that snapshot when the writer closes.
    pipe.write_text('''
struct stream { int id, is_autostarted; };
static int pipe_autostart_id, fail_start;
static struct stream input;
static int player_playback_start_byid(int id) {
  struct stream *pipe = &input;
  struct stream *source = &input;
  if (fail_start)
    return -1;
  source->id = id;
  pipe->is_autostarted = (source->id == pipe_autostart_id);
  return 0;
}
static void pipe_read_cb(struct stream *pipe) {
  int ret;
  ret = player_playback_start_byid(pipe->id);
  if (ret < 0)
    {
      return;
    }

  pipe_autostart_id = pipe->id;
}
''')
    prepare(root, path)
    out = (root / 'homesounds.conf').read_text()
    for required in ['trusted_networks = { "localhost" }', 'bind_address = "127.0.0.1"',
                     'allow_origin = ""', 'websocket_interface = "lo0"', 'start_buffer_ms = 500',
                     'pipe_autostart = true', 'pipe_sample_rate = 48000', 'pipe_bits_per_sample = 16',
                     f'directories = {{ "{path}" }}']:
        assert required in [s.strip() for s in out.splitlines()], required
    assert 'type == SOCK_DGRAM' in (src / 'misc.c').read_text()
    assert '127.0.0.1' in (src / 'ptpd.c').read_text()
    # Compile the actual generated C branch in isolation. No socket is opened.
    patch = (src / 'misc.c').read_text().split('\n', 2)[2]
    check = root / 'check.c'
    check.write_text(pipe.read_text() + '''
#include <assert.h>
#include <string.h>
#include <sys/socket.h>
static int uses_lan(int type, const char *log_service_name) {
    const char *bind_address = "127.0.0.1";
''' + patch + '''
  return bind_address == NULL;
}
int main(void) {
    struct stream watched = { .id = 42 };
    for (int run = 0; run < 2; run++) {
        pipe_read_cb(&watched);
        assert(input.is_autostarted); // EOF follows the autostop branch
        pipe_autostart_id = 0; // pipe_watch_reset after EOF
        input.is_autostarted = 0;
    }
    fail_start = 1;
    pipe_read_cb(&watched);
    assert(pipe_autostart_id == 0);
    fail_start = 0;
    assert(player_playback_start_byid(watched.id) == 0);
    assert(!input.is_autostarted); // manual playback waits for more data
    assert(!uses_lan(SOCK_STREAM, "httpd"));
    assert(!uses_lan(SOCK_STREAM, "AirPlay timing"));
    assert(!uses_lan(SOCK_DGRAM, "unrelated"));
    assert(uses_lan(SOCK_DGRAM, "AirPlay timing"));
    assert(uses_lan(SOCK_DGRAM, "AirPlay control"));
    assert(uses_lan(SOCK_DGRAM, "RAOP timing"));
    assert(uses_lan(SOCK_DGRAM, "RAOP control"));
}
''')
    subprocess.run(['cc', '-Wall', '-Werror', str(check), '-o', str(root / 'check')], check=True)
    subprocess.run([str(root / 'check')], check=True)
    for bad in [template.replace('bind_address', 'missing'), template.replace('lan', 'any'),
                template.replace('3689', '3690'), template.replace('general {', 'other {'),
                template.replace('pipe_autostart', 'missing'), template + 'bind_address = "::"\n',
                template + 'pipe_sample_rate = 44100\n']:
        try:
            configure(bad, path, 'demo')
        except ValueError:
            continue
        raise AssertionError("An invalid template was accepted")

builder = Path('build.sh').read_text()
assert 'INSTALL=0' in builder and '--install) INSTALL=1' in builder
assert builder.index('if [ "$INSTALL" -eq 0 ]; then exit 0; fi') < builder.index('LSREGISTER=')
assert 'security find-identity' not in builder
assert 'AIRPLAY_FLAG_ONE_TIME_PAIRING_REQUIRED' not in Path('setup.sh').read_text()
print('Packaging checks passed')
PY

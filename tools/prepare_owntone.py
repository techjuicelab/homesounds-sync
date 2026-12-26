"""Prepare only the verified OwnTone source tree. Never edit a live installation."""
import os
import pwd
import sys
from pathlib import Path


def replace_once(text, old, new):
    if text.count(old) != 1:
        raise ValueError(f"Unexpected OwnTone source or template around {old!r}")
    return text.replace(old, new, 1)


def configure(template, media, user):
    # Refuse source layout changes rather than accidentally relying on upstream
    # defaults for web access or assuming a different PCM format.
    if any(c in str(media) + user for c in '\\"\n\r$'):
        raise ValueError("Unsupported characters in username or media path")
    replacements = [
        ('uid = "@OWNTONE_USER@"', f'uid = "{user}"'),
        ('#\ttrusted_networks = { "lan" }', '\ttrusted_networks = { "localhost" }'),
        ('#\tbind_address = "::"', '\tbind_address = "127.0.0.1"\n\tallow_origin = ""'),
        ('#\twebsocket_port = 3688', '\twebsocket_port = 3688\n\twebsocket_interface = "lo0"'),
        ('#\tstart_buffer_ms = 2250', '\tstart_buffer_ms = 500'),
        ('directories = { "/srv/music" }', f'directories = {{ "{media}" }}'),
        ('#\tpipe_autostart = true', '\tpipe_autostart = true\n\tpipe_sample_rate = 48000\n\tpipe_bits_per_sample = 16'),
    ]
    for old, new in replacements:
        template = replace_once(template, old, new)
    template = template.replace('@localstatedir@', str(media.parent / "var")).replace('@PACKAGE@', 'owntone')
    section = None
    active = {}
    for line in map(str.strip, template.splitlines()):
        if not line or line.startswith('#'):
            continue
        if line.endswith('{') and '=' not in line:
            section = line[:-1].strip()
        elif line == '}':
            section = None
        elif '=' in line:
            key = line.split('=', 1)[0].strip().casefold()
            active.setdefault(key, []).append((section, line))
    required = ['port = 3689']
    for _, new in replacements:
        required.extend(new.splitlines())
    for setting in required:
        key = setting.split('=', 1)[0].strip()
        scope = 'library' if key in ('directories', 'port') or key.startswith('pipe_') else 'general'
        if active.get(key) != [(scope, setting.strip())]:
            raise ValueError(f"Missing or ambiguous OwnTone setting: {key}")
    return template


def prepare(root, media):
    config = configure((root / 'owntone.conf.in').read_text(), media, pwd.getpwuid(os.getuid()).pw_name)
    # In 29.4 the *same* bind_address applies to the HTTP API, the AirPlay
    # control/timing sockets and the PTP clock. Keep the management sockets
    # private and restore the upstream LAN default only for speaker traffic.
    for filename, name in [('airplay.c', 'AirPlay'), ('raop.c', 'RAOP')]:
        source = (root / "src/outputs" / filename).read_text()
        for service in ('timing', 'control'):
            if f'"{name} {service}"' not in source:
                raise ValueError(f"Unexpected service name in {filename}")
    misc = root / "src/misc.c"
    ptp = root / "src/ptpd.c"
    declaration = '  const char *bind_address = cfg_getstr(cfg_getsec(cfg, "general"), "bind_address");'
    udp = """
  if (type == SOCK_DGRAM && bind_address && strcmp(bind_address, "127.0.0.1") == 0 &&
      (strcmp(log_service_name, "AirPlay timing") == 0 || strcmp(log_service_name, "AirPlay control") == 0 ||
       strcmp(log_service_name, "RAOP timing") == 0 || strcmp(log_service_name, "RAOP control") == 0))
    bind_address = NULL;
"""
    anchor = '  bool v6_enabled = cfg_getbool(cfg_getsec(cfg, "general"), "ipv6");'
    old = declaration + '\n' + anchor
    patched_misc = replace_once(misc.read_text(), old, old + '\n' + udp)
    old = 'if (bind_address && strcmp(bind_address, "::") == 0)'
    patched_ptp = replace_once(ptp.read_text(), old,
                               'if (bind_address && (strcmp(bind_address, "::") == 0 || strcmp(bind_address, "127.0.0.1") == 0))')

    # In 29.4 player_playback_start_byid synchronously calls the pipe's setup().
    # Publish the id before setup snapshots is_autostarted, or EOF will be
    # mistaken for an idle manual stream. Keep the upstream watch reset on stop.
    pipe = root / "src/inputs/pipe.c"
    source = pipe.read_text()
    if source.count('pipe->is_autostarted = (source->id == pipe_autostart_id);') != 1:
        raise ValueError("Unexpected OwnTone pipe setup")
    marker = '  pipe_autostart_id = pipe->id;'
    start = '  ret = player_playback_start_byid(pipe->id);\n  if (ret < 0)\n    {'
    source = replace_once(source, '\n\n' + marker + '\n}', '\n}')
    patched_pipe = replace_once(source, start, marker + '\n' + start + '\n      pipe_autostart_id = 0;')

    misc.write_text(patched_misc)
    ptp.write_text(patched_ptp)
    pipe.write_text(patched_pipe)
    (root / 'homesounds.conf').write_text(config)


if __name__ == '__main__':
    prepare(Path(sys.argv[1]), Path(sys.argv[2]))

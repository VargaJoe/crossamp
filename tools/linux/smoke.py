# CrossAmp - Copyright (c) 2026 VargaJoe
# SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

"""Release desktop probe. Invoke only through smoke.sh inside its private session."""
from array import array
import json
import os
from pathlib import Path
import shutil
import subprocess as sp
import sys
import threading
import time

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'tests'))
from remote_fixture_server import FixtureServer


def xdo(*args):
    return sp.check_output(['xdotool', *map(str, args)], text=True).strip()


def window(title):
    # A Flutter engine can destroy an X window while xdotool walks the tree.
    # Repeat that query instead of counting a failed lookup as proof of hide.
    for attempt in range(5):
        result = sp.run(['xdotool', 'search', '--onlyvisible', '--name', f'^{title}$'],
                        text=True, capture_output=True)
        if 'BadWindow' in result.stderr and attempt < 4:
            time.sleep(0.1)
            continue
        if result.returncode == 1 and not result.stderr:
            return None
        if result.stderr:
            raise RuntimeError(result.stderr)
        result.check_returncode()
        return result.stdout.splitlines()[0]


def bounds(handle):
    fields = dict(line.split('=') for line in xdo('getwindowgeometry', '--shell', handle).splitlines())
    return tuple(int(fields[key]) for key in ('X', 'Y', 'WIDTH', 'HEIGHT'))


def click(handle, x, y):
    xdo('mousemove', '--window', handle, x, y, 'click', 1)


def wait_for(label, predicate, timeout=12):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        result = predicate()
        if result:
            print('PASS', label)
            return result
        time.sleep(0.1)
    raise RuntimeError(f'Timed out waiting for {label}')


def tone(path, frequency):
    sp.run(['ffmpeg', '-v', 'error', '-nostdin', '-f', 'lavfi', '-i',
            f'sine=frequency={frequency}:sample_rate=48000', '-t', '30',
            '-ac', '2', str(path)], check=True)


def audio_matches(recording, start, frequency):
    # Require a fresh quarter-second of monitor PCM after the button press.
    length = 12000
    if recording.stat().st_size < start + length * 2:
        return False
    with recording.open('rb') as stream:
        stream.seek(-length * 2, os.SEEK_END)
        samples = array('h')
        samples.fromfile(stream, length)
    peak = max(map(abs, samples))
    if frequency == 0:
        return peak < 8
    crossings = sum(a <= 0 < b for a, b in zip(samples, samples[1:]))
    return peak > 100 and abs(crossings * 4 - frequency) <= 12


def check_pickers(binary, home):
    """Start with an empty profile and use Zenity's real file dialogs."""
    data = home / 'fresh-data'
    profile = data / 'app.crossamp.player/player.json'
    app = sp.Popen([binary], cwd=home, env={**os.environ, 'XDG_DATA_HOME': str(data)})
    try:
        main = wait_for('fresh player', lambda: window('CrossAmp'))
        wait_for('initial playlist', lambda: window('CrossAmp - playlist'))

        def choose(key, title, source):
            xdo('windowactivate', '--sync', main, 'key', '--clearmodifiers', key)
            if key == 'ctrl+o':
                # The desktop source menu asks for the queue mode first.
                time.sleep(0.7)
                xdo('key', 'Down', 'Return')
            dialog = wait_for(title, lambda: window(title))
            xdo('windowactivate', '--sync', dialog, 'key', '--clearmodifiers', 'ctrl+l')
            time.sleep(0.3)
            xdo('type', '--clearmodifiers', '--delay', 4, source)
            # GTK may consume Return to complete a path that includes spaces.
            time.sleep(0.5)
            _, _, width, height = bounds(dialog)
            click(dialog, width - 50, height - 23)

        skin = ROOT / 'extras/night-shift/CrossAmp - Night Shift.wsz'
        choose('ctrl+k', 'Open Winamp skin', skin)
        wait_for('skin selected', lambda: profile.exists() and
                 json.loads(profile.read_text()).get('skinPath') == str(skin))
        choose('ctrl+o', 'Open local audio', home / 'local.wav')
        wait_for('audio selected', lambda: any(
            item.get('path') == str(home / 'local.wav')
            for item in json.loads(profile.read_text()).get('tracks', [])))
        click(main, 268, 7)
        assert app.wait(timeout=10) == 0
    except Exception:
        sp.run(['import', '-window', 'root', str(ROOT / 'build/linux/smoke/picker-failure.png')])
        raise
    finally:
        if app.poll() is None:
            app.kill()
            app.wait()


def check_renderer(main, output):
    def toggle():
        xdo('windowactivate', '--sync', main, 'key', '--clearmodifiers', 'ctrl+shift+v')

    toggle()
    view = wait_for('visualization window', lambda: window('CrossAmp - visualization'))

    def pixels():
        left, top, width, height = bounds(view)
        region = f'{width - 100}x{height - 110}+{left + 50}+{top + 45}'
        return sp.check_output(['import', '-window', 'root', '-crop', region,
                                '-depth', '8', 'rgb:-'])

    def rendered():
        data = pixels()
        return data if sum(value > 24 for value in data) > 200 else None

    first = wait_for('nonblank MilkDrop frame', rendered)
    wait_for('animated MilkDrop frames', lambda: (frame := rendered()) and frame != first)
    sp.run(['import', '-window', 'root', str(output / 'milkdrop.png')], check=True)
    original = bounds(view)
    click(view, 50, original[3] - 27)
    wait_for('fullscreen', lambda: bounds(view) == (0, 0, 1600, 1200))
    wait_for('fullscreen frame', rendered)
    click(view, 50, 1200 - 27)
    wait_for('restore visualization', lambda: bounds(view) == original)
    toggle()
    wait_for('hide visualizer', lambda: not window('CrossAmp - visualization'))


def exercise(binary, home, server):
    output = ROOT / 'build/linux/smoke'
    output.mkdir(parents=True, exist_ok=True)
    profile = home / 'data/app.crossamp.player/player.json'
    profile.parent.mkdir(parents=True)
    settings = {'selected': 'bundled:CrossAmp - stereo aurora.milk', 'fps': 15}
    if preset := os.getenv('CROSSAMP_SMOKE_PRESET'):
        # Restore a managed copy. No file-picker or import UI is involved.
        source = Path(preset).resolve(strict=True)
        package = profile.parent / 'visualizations/imports/package-demo'
        package.mkdir(parents=True)
        copy = shutil.copyfile(source, package / source.name)
        settings.update(selected='demo', imports=[
            {'id': 'demo', 'title': source.stem, 'path': str(copy), 'bundled': False}
        ])
    settings_file = profile.with_name('visualizations.json')
    settings_file.write_text(json.dumps(settings))
    skin = ROOT / 'extras/night-shift/CrossAmp - Night Shift.wsz'
    if not skin.is_file():
        raise FileNotFoundError(skin)
    profile.write_text(json.dumps({
        'eqVisible': True, 'playlistVisible': True, 'skinPath': str(skin),
        'tracks': [
            {'path': str(home / 'local.wav'), 'title': 'Local 440 Hz'},
            {'path': f'crossamp-live:http://127.0.0.1:{server.server_port}/radio',
             'title': 'Radio 880 Hz'},
        ],
    }))
    pcm = home / 'monitor.raw'
    with pcm.open('wb') as stream:
        monitor = sp.Popen(['parec', '-d', 'crossamp_test.monitor', '--raw',
                            '--rate=48000', '--channels=1', '--format=s16le',
                            '--latency-msec=50'], stdout=stream)
    app_log = home / 'app.log'
    with app_log.open('wb') as log:
        app = sp.Popen([binary], cwd=home, stdout=log, env={**os.environ, 'G_MESSAGES_DEBUG': 'all'})
    try:
        main = wait_for('player', lambda: window('CrossAmp'))
        eq = wait_for('equalizer', lambda: window('CrossAmp - equalizer'))
        playlist = wait_for('playlist', lambda: window('CrossAmp - playlist'))
        time.sleep(1)
        handles = (main, eq, playlist)
        before = [bounds(h) for h in handles]
        print('Window geometry:', before)
        x, y, w, h = before[0]
        assert (w, h) == (275, 116)
        assert before[1] == (x, y + h, w, h)
        assert before[2][:3] == (x, y + 2 * h, w)
        # Leave enough space on the right for the visualization window.
        dx, dy = 250 - x, 270 - y
        xdo('windowmove', main, x + dx, y + dy)
        wait_for('docked movement', lambda: all(
            bounds(handle) == (left + dx, top + dy, width, height)
            for handle, (left, top, width, height) in zip(handles, before)))
        click(main, 252, 64)
        wait_for('hide playlist', lambda: not window('CrossAmp - playlist'))
        click(main, 252, 64)
        wait_for('restore playlist', lambda: window('CrossAmp - playlist'))
        click(eq, 23, 24)
        wait_for('persist EQ', lambda: json.loads(profile.read_text()).get('eqEnabled'))
        for button, frequency in [(50, 440), (73, 0), (50, 440), (119, 880), (96, 0)]:
            click(main, button, 97)
            start = pcm.stat().st_size
            wait_for(f'button {button}, monitor {frequency} Hz',
                     lambda: audio_matches(pcm, start, frequency))
            xdo('mousemove', 1, 1)
            if frequency == 440:
                sp.run(['import', '-window', 'root', str(output / 'desktop.png')], check=True)
            if frequency == 880:
                check_renderer(main, output)
                assert 'MilkDrop preset loaded' in app_log.read_text()
                assert 'MilkDrop received PCM' in app_log.read_text()
                assert json.loads(settings_file.read_text())['selected'] == settings['selected']
                start = pcm.stat().st_size
                wait_for('radio after closing renderer', lambda: audio_matches(pcm, start, 880))
        click(main, 258, 7)
        wait_for('shade', lambda: bounds(main)[3] == 14)
        click(main, 258, 7)
        wait_for('expand', lambda: bounds(main)[3] == 116)
        click(main, 268, 7)
        code = app.wait(timeout=10)
        assert code == 0, f'Player exited with status {code}'
        state = json.loads(profile.read_text())
        assert state['skinPath'] == str(skin) and state['eqEnabled']
        print('PASS clean exit and saved profile')
    except Exception:
        print('Player exit status:', app.poll())
        print(app_log.read_text(errors='replace')[-3000:])
        sp.run(['import', '-window', 'root', str(output / 'failure.png')])
        raise
    finally:
        for child in (app, monitor):
            if child.poll() is None:
                child.terminate()
                try:
                    child.wait(timeout=3)
                except sp.TimeoutExpired:
                    child.kill()
                    child.wait()


if __name__ == '__main__':
    home = Path.home()
    if os.getenv('PULSE_RUNTIME_PATH') != str(home / 'pulse') or not __debug__:
        sys.exit('Run bash tools/linux/smoke.sh with Python assertions enabled.')
    tone(home / 'local.wav', 440)
    tone(home / 'tone.mp3', 880)
    with FixtureServer(('127.0.0.1', 0), home) as server:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        exercise(sys.argv[1], home, server)
        if os.getenv('CROSSAMP_SMOKE_PICKERS') == '1':
            check_pickers(sys.argv[1], home)

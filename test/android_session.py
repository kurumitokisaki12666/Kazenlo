"""CI only: newly created x86 emulator with the bundled synthetic profile."""
import pathlib
import re
import subprocess
import time
import xml.etree.ElementTree as ET

APP = 'com.kazenlo.kazenlo'


def shell(*args):
    return subprocess.check_output(['adb', 'shell', *map(str, args)], text=True).strip()


def screen(label):
    path = pathlib.Path('/tmp/overview-' + label + '.png')
    path.write_bytes(subprocess.check_output(['adb', 'exec-out', 'screencap', '-p']))


def wait_for(predicate, seconds=22):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        value = predicate()
        if value:
            return value
        time.sleep(1)
    raise TimeoutError(predicate.__name__)


def find_button(pattern, package):
    shell('uiautomator', 'dump', '/data/local/tmp/ui.xml')
    for node in ET.fromstring(shell('cat', '/data/local/tmp/ui.xml')).iter('node'):
        if node.get('package') != package:
            continue
        if re.search(pattern, node.get('content-desc', '') + node.get('text', '')):
            a, b, c, d = map(int, re.findall(r'\d+', node.get('bounds')))
            return (a + c) // 2, (b + d) // 2


def processes():
    result = {}
    for line in shell('ps', '-A', '-w', '-o', 'PID,ARGS').splitlines():
        cols = line.split()
        if len(cols) < 2:
            continue
        name = cols[1]
        if name == APP:
            result['ui'] = cols[0]
        elif name == APP + ':vpn':
            result['service'] = cols[0]
        elif name.endswith('/libavenroute.so') and APP in name:
            result['rust'] = cols[0]
    return result


def memory(stage):
    stats = {}
    for name, pid in processes().items():
        dump = shell('dumpsys', 'meminfo', pid)
        match = re.search(r'TOTAL PSS:\s*(\d+)', dump) or re.search(r'\bTOTAL\s+(\d+)', dump)
        assert match, name
        stats[name] = int(match[1])
    print(stage, stats, 'total PSS KiB', sum(stats.values()), flush=True)
    return stats


def launch():
    output = shell('am', 'start', '-W', '-n', APP + '/.MainActivity')
    print('am start TotalTime ms', re.findall(r'TotalTime: (\d+)', output), flush=True)


def main():
    assert shell('getprop', 'ro.kernel.qemu') == '1' or shell('getprop', 'ro.boot.qemu') == '1'
    launch()
    time.sleep(6)
    screen('initial')
    print('initial processes', list(processes()), flush=True)
    wait_for(lambda: 'rust' in processes())
    button = wait_for(lambda: find_button('^连接 VPN', APP))
    shell('input', 'tap', *button)
    accept = wait_for(lambda: find_button('^(OK|Allow)$', 'com.android.vpndialogs'))
    shell('input', 'tap', *accept)
    time.sleep(5)
    screen('connected')
    wait_for(lambda: find_button('断开 VPN', APP))
    before = processes()
    assert set(before) == {'ui', 'rust', 'service'}
    memory('connected')
    shell('input', 'keyevent', 'HOME')
    wait_for(lambda: 'ui' not in processes(), 8)
    for delay in [1, 9, 50]:
        time.sleep(delay)
        assert set(memory('background')) == {'rust', 'service'}
    launch()
    wait_for(lambda: find_button('断开 VPN', APP))
    after = processes()
    assert before['ui'] != after['ui']
    assert all(before[name] == after[name] for name in ['rust', 'service'])
    print('PASS: service and core PIDs survived UI retirement')
    shell('input', 'tap', *find_button('断开 VPN', APP))
    wait_for(lambda: find_button('^连接 VPN', APP))
    shell('input', 'keyevent', 'HOME')
    wait_for(lambda: 'rust' not in processes())
    print('PASS: disconnected and released core')


if __name__ == '__main__':
    try:
        main()
    except Exception:
        if shell('getprop', 'ro.boot.qemu') == '1' or shell('getprop', 'ro.kernel.qemu') == '1':
            screen('failure')
            print('processes at failure', list(processes()))
        raise

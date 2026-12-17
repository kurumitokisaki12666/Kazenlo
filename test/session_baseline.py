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
    try:
        shell('uiautomator', 'dump', '/data/local/tmp/ui.xml')
    except subprocess.CalledProcessError:
        return None
    for node in ET.fromstring(shell('cat', '/data/local/tmp/ui.xml')).iter('node'):
        if node.get('package') != package:
            continue
        if re.search(pattern, node.get('content-desc', '') + node.get('text', '')):
            a, b, c, d = map(int, re.findall(r'\d+', node.get('bounds')))
            return (a + c) // 2, (b + d) // 2


def processes():
    result = {}
    rows = [line.split(None, 2) for line in shell('ps', '-A', '-o', 'PID,PPID,NAME').splitlines()[1:]]
    for role, name in [('ui', APP), ('service', APP + ':vpn')]:
        pids = shell('pidof', name, '||', 'true').split()
        if len(pids) == 1:
            result[role] = pids[0]
    children = [(pid, name) for pid, parent, name in rows if parent == result.get('service')]
    for pid, name in children:
        if 'avenroute' in name.lower():
            result['rust'] = pid
    if len(children) == 1 and 'rust' not in result:
        pid = children[0][0]
        if 'libavenroute' in shell('cat', '/proc/' + pid + '/comm', '2>/dev/null', '||', 'true').lower():
            result['rust'] = pid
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
    print('Checking native process', flush=True)
    wait_for(lambda: 'rust' in processes())
    print('Checking connect button', flush=True)
    button = wait_for(lambda: find_button('^连接 VPN', APP))
    shell('input', 'tap', *button)
    print('Checking consent', flush=True)
    accept = wait_for(lambda: find_button('^(OK|Allow)$', 'com.android.vpndialogs'))
    shell('input', 'tap', *accept)
    time.sleep(5)
    screen('connected')
    wait_for(lambda: find_button('断开 VPN', APP))
    print('Checking connected state', flush=True)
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
            for row in shell('ps', '-A', '-o', 'PID,PPID,NAME').splitlines():
                if 'avenroute' in row.lower() or 'kazenlo' in row.lower():
                    print(row[:80])
            for line in shell('logcat', '-d', '-t', '500', '-s', 'AndroidRuntime:E').splitlines():
                if 'Exception' in line or 'kazenlo.' in line:
                    print(line[:120])
        raise

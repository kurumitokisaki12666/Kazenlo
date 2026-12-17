"""Read-only PSS sampling. Does not launch apps, change the VPN or read UI content.

Run on an already connected device while Kazenlo is foreground, then use Home.
Only process roles and memory counters are printed. An incomplete sample fails.
"""
from android_session import memory, processes
import time


def main():
    start = processes()
    assert set(start) == {'ui', 'rust', 'service'}, 'Expected running UI, service and core'
    memory('foreground')
    deadline = time.monotonic() + 90
    while 'ui' in processes():
        if time.monotonic() > deadline:
            raise TimeoutError('UI did not retire')
        time.sleep(.25)
    at = time.monotonic()
    for seconds in [0, 10, 60, 600]:
        time.sleep(max(0, at + seconds - time.monotonic()))
        now = processes()
        assert now == {k: start[k] for k in ['rust', 'service']}, 'Unexpected process state'
        assert set(memory(f'background +{seconds}s')) == {'rust', 'service'}


if __name__ == '__main__':
    main()

// SPDX-License-Identifier: GPL-2.0-or-later
// The mouse pointer is never seen on a touch screen: hidden while only
// touch is there, shown again when a mouse or a touchpad is plugged in (USB
// OTG, Bluetooth), hidden again when the last one goes. On every screen the
// extension runs on: the desktop, the lock screen and the login screen.
//
// Why GNOME showed it at all (mutter 50.1, src/backends/meta-backend.c):
// mutter hides the pointer at start when a touchscreen is present, and on
// every touch, but shows it on any motion whose source is a pointer device,
// and its own pointer moves count as such. The pointer starts at 90 % of the
// screen's width and height (init_pointer_position); when the screen turns
// (a new layout of the views) a pointer left outside the screen is put back
// on it by a motion of mutter's virtual pointer (meta-seat-impl.c,
// ensure_pointer_onscreen). So turning the screen showed the pointer (in
// portrait it sits at 90 % of the long side, outside the landscape
// screen), and it stayed until the next touch: on the lock screen, which
// wakes without a touch, too. A warp asked by an app does the same.
//
// How: while the seat is in touch mode (mutter's own rule,
// meta-seat-impl.c update_touch_mode: a touchscreen and no mouse or
// touchpad among the real input devices; a convertible's tablet-mode
// switch decides on its own), the extension holds an inhibitor of the
// pointer's visibility (MetaCursorTracker; GNOME's lock screen and
// magnifier hide it the same way), so no motion of any source shows it.
// When touch mode ends (a mouse arrives) the inhibitor goes; the new mouse
// also puts the pointer in the middle of the screen, so that it shows at
// once where it is easy to find (mutter itself keeps it hidden until the
// mouse moves: a touchscreen is there); from then on mutter's own rule
// applies (hidden on a touch, shown when the mouse moves). Without a
// touchscreen (a PC) touch mode is never on and nothing changes.
import Clutter from 'gi://Clutter';

import * as Main from 'resource:///org/gnome/shell/ui/main.js';

export class TouchPointer {
    constructor() {
        this._tracker = global.backend.get_cursor_tracker();
        this._seat = global.stage.context.get_backend().get_default_seat();
        this._inhibited = false;
        this._seat.connectObject(
            'notify::touch-mode', () => this._sync(),
            'device-added', (_seat, device) => this._added(device), this);
        this._sync();
    }

    _sync() {
        const touch = this._seat.get_touch_mode();
        if (touch && !this._inhibited) {
            this._tracker.inhibit_cursor_visibility();
            this._inhibited = true;
        } else if (!touch && this._inhibited) {
            this._tracker.uninhibit_cursor_visibility();
            this._inhibited = false;
        }
    }

    // a mouse or a touchpad just came (a real device, with a node in
    // /dev/input): the pointer in the middle of the main screen. The move
    // is a motion of mutter's virtual pointer, which shows the pointer; it
    // comes after mutter's own handler of this signal (connected first),
    // which hid it, and whether touch mode has ended yet or ends a moment
    // later does not matter: the inhibitor alone kept it hidden.
    _added(device) {
        const type = device.get_device_type();
        if (type !== Clutter.InputDeviceType.POINTER_DEVICE &&
            type !== Clutter.InputDeviceType.TOUCHPAD_DEVICE)
            return;
        if (!device.get_device_node())
            return;
        const monitor = Main.layoutManager.primaryMonitor;
        if (!monitor)
            return;
        this._seat.warp_pointer(
            Math.round(monitor.x + monitor.width / 2),
            Math.round(monitor.y + monitor.height / 2));
    }

    destroy() {
        this._seat.disconnectObject(this);
        if (this._inhibited) {
            this._tracker.uninhibit_cursor_visibility();
            this._inhibited = false;
        }
    }
}

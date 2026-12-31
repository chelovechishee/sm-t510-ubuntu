// SPDX-License-Identifier: GPL-2.0-or-later
// The driver of tools/test-screen-relock.py, inside the headless Shell: runs
// what the test sends (org.a13.RelockTest.Eval) with the Shell's own objects,
// the virtual keyboard and touchscreen at hand. For the PC's tests only.
import Clutter from 'gi://Clutter';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import * as MessageTray from 'resource:///org/gnome/shell/ui/messageTray.js';
import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';

const IFACE = `<node><interface name="org.a13.RelockTest">
  <method name="Eval"><arg type="s" direction="in"/><arg type="s" direction="out"/></method>
</interface></node>`;
const AsyncFunction = (async () => {}).constructor;

const wait = ms => new Promise(r => GLib.timeout_add(GLib.PRIORITY_DEFAULT, ms, () => {
    r();
    return GLib.SOURCE_REMOVE;
}));

export default class RelockTest extends Extension {
    enable() {
        if (this._impl)
            return;
        const seat = global.stage.context.get_backend().get_default_seat();
        this._touch = seat.create_virtual_device(Clutter.InputDeviceType.TOUCHSCREEN_DEVICE);
        this._keys = seat.create_virtual_device(Clutter.InputDeviceType.KEYBOARD_DEVICE);
        this._impl = Gio.DBusExportedObject.wrapJSObject(IFACE, this);
        this._impl.export(Gio.DBus.session, '/org/a13/RelockTest');
        Gio.DBus.session.own_name('org.a13.RelockTest', Gio.BusNameOwnerFlags.NONE, null, null);
    }

    // (the lock and the unlock must not stop the test)
    disable() {}

    async EvalAsync([code], invocation) {
        const us = () => GLib.get_monotonic_time();
        const key = async sym => {
            this._keys.notify_keyval(us(), sym, Clutter.KeyState.PRESSED);
            await wait(60);
            this._keys.notify_keyval(us(), sym, Clutter.KeyState.RELEASED);
            await wait(60);
        };
        const tap = async (x, y) => {
            this._touch.notify_touch_down(us(), 0, x, y);
            await wait(60);
            this._touch.notify_touch_up(us(), 0);
            await wait(60);
        };
        const a13 = Main.extensionManager.lookup('a13-phone@a13')?.stateObj;
        let out;
        try {
            const mod = name => import(`file://${Main.extensionManager.lookup('a13-phone@a13').path}/${name}`);
            out = await new AsyncFunction('Main', 'MessageTray', 'Clutter', 'Gio', 'GLib', 'a13',
                'key', 'tap', 'wait', 'touch', 'us', 'mod', code)(
                Main, MessageTray, Clutter, Gio, GLib, a13, key, tap, wait, this._touch, us, mod);
        } catch (e) {
            out = {error: `${e.message}\n${e.stack}`};
        }
        invocation.return_value(new GLib.Variant('(s)', [JSON.stringify(out ?? null)]));
    }
}

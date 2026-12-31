// SPDX-License-Identifier: GPL-2.0-or-later
// A lock screen that nobody lit goes dark again.
//
// The charger's cable, a notification or a call lights the locked screen
// with nobody near. GNOME darkens it again by idle watches, and mutter
// stops those for as long as anyone holds an idle inhibitor (an app that
// plays, one that was never let go): the screen then stays on until the
// battery is empty (the tablet, the night of 12-31). So, while the
// session is locked and the screen lit:
// - lit by nobody: dark ALONE_MS after the last wake;
// - lit or used by a person (the power key, a lift, any key or touch):
//   dark PERSON_MS after the last input, later than GNOME's own 30 s, so
//   GNOME comes first whenever it works.
// The screen goes off the way the power key does it (powerKey.js sleep()).
// Never during a call or while one rings, an alarm rings, the SOS dialog
// is open or a face is being looked for.
//
// One timer, only while locked and lit after a wake; nothing polls. An
// input is told from the charger (mutter counts both as activity) by the
// event being handled when the idle watch fires: there is none for the
// charger.
import Clutter from 'gi://Clutter';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';

import * as Main from 'resource:///org/gnome/shell/ui/main.js';

import * as Calls from './calls.js';
import {sosOpen} from './sos.js';

const ALONE_MS = 15000;        // gsd-power's own time for a wake (POWER_UP_TIME_ON_AC)
const PERSON_MS = 45000;       // over screenOff.js's LIT_MS and gsd-power's 30 s
// an input this long before the screen came on is what lit it
const JUST_MS = 2000;

const now = () => GLib.get_monotonic_time() / 1000;

export class Relock {
    // powerKey: powerKey.js's PowerKey; faceRunning: () => a face is looked for
    constructor(powerKey, faceRunning = () => false) {
        this._powerKey = powerKey;
        this._faceRunning = faceRunning;
        this._lit = true;
        this._timer = 0;
        this._wokeAt = 0;
        this._person = false;
        this._personAt = -Infinity;
        this._watchId = 0;
        this._idle = global.backend.get_core_idle_monitor();
        this._calls = Calls.acquire();
        this._calls.connectObject('changed', () => this._callsChanged(), this);
        this._cancel = new Gio.Cancellable();
        Gio.DBusProxy.new_for_bus(Gio.BusType.SESSION, Gio.DBusProxyFlags.DO_NOT_CONNECT_SIGNALS,
            null, 'org.gnome.Mutter.DisplayConfig', '/org/gnome/Mutter/DisplayConfig',
            'org.gnome.Mutter.DisplayConfig', this._cancel, (o, result) => {
                try {
                    this._displayConfig = Gio.DBusProxy.new_for_bus_finish(result);
                } catch (e) {
                    if (!e.matches(Gio.IOErrorEnum, Gio.IOErrorEnum.CANCELLED))
                        console.warn(`a13-phone: relock: no DisplayConfig: ${e.message}`);
                    return;
                }
                this._displayConfig.connectObject('g-properties-changed', () => this._sync(), this);
                this._lit = this._isLit();
            });
        Main.sessionMode.connectObject('updated', () => this._locked(), this);
        Main.screenShield?.connectObject('wake-up-screen', () => this._woken(), this);
        this._locked();
    }

    destroy() {
        this._cancel.cancel();
        this._displayConfig?.disconnectObject(this);
        this._displayConfig = null;
        Main.sessionMode.disconnectObject(this);
        Main.screenShield?.disconnectObject(this);
        this._calls.disconnectObject(this);
        Calls.release();
        this._stop();
        this._unwatch();
    }

    // standby (1), suspend (2) and off (3) are dark
    _isLit() {
        const mode = this._displayConfig?.get_cached_property('PowerSaveMode')?.unpack() ?? 0;
        return !(mode >= 1 && mode <= 3);
    }

    _sync() {
        const lit = this._isLit();
        if (lit === this._lit)
            return;
        this._lit = lit;
        if (!lit) {
            this._stop();
            this._person = false;
            this._watch();
        } else {
            this._woken();
        }
    }

    _locked() {
        if (Main.sessionMode.isLocked) {
            this._watch();
        } else {
            this._stop();
            this._unwatch();
            this._person = false;
        }
    }

    // ---- a person ---------------------------------------------------------

    // the next activity (one watch, one call: not every event of a touch)
    _watch() {
        if (this._watchId || !Main.sessionMode.isLocked)
            return;
        this._watchId = this._idle.add_user_active_watch(() => {
            this._watchId = 0;
            if (!Clutter.get_current_event()) {
                this._watch();      // the charger
                return;
            }
            // (from here on the idle time says when the last input was)
            this._person = true;
            this._personAt = now();
        });
    }

    _unwatch() {
        if (this._watchId)
            this._idle.remove_watch(this._watchId);
        this._watchId = 0;
    }

    // ---- the lit lock screen ------------------------------------------------

    // the screen came on, or a wake while it is on
    _woken() {
        if (!Main.sessionMode.isLocked)
            return;
        this._wokeAt = now();
        const key = this._powerKey?.wokeAt ?? -Infinity;
        if (this._wokeAt - Math.max(key, this._personAt) < JUST_MS)
            this._person = true;
        this._start();
    }

    _callsChanged() {
        // (a call or an alarm over: its screen a while longer)
        if (!this._waiting || this._busyWithCall)
            return;
        this._waiting = false;
        this._woken();
    }

    get _busyWithCall() {
        return !!(this._calls.inCall || this._calls.ringing);
    }

    _due() {
        return this._person
            ? Math.max(this._wokeAt, now() - this._idle.get_idletime()) + PERSON_MS
            : this._wokeAt + ALONE_MS;
    }

    _start() {
        this._stop();
        if (!this._lit)
            return;
        this._timer = GLib.timeout_add(GLib.PRIORITY_DEFAULT,
            Math.max(50, Math.ceil(this._due() - now())), () => {
                this._timer = 0;
                this._expired();
                return GLib.SOURCE_REMOVE;
            });
        GLib.Source.set_name_by_id(this._timer, '[a13-phone] lock screen dark again');
    }

    _stop() {
        if (this._timer)
            GLib.source_remove(this._timer);
        this._timer = 0;
        this._waiting = false;
    }

    _expired() {
        if (!this._lit || !Main.sessionMode.isLocked)
            return;
        if (this._busyWithCall) {
            this._waiting = true;       // until calls.js says 'changed'
            return;
        }
        if (sosOpen() || this._faceRunning()) {
            this._woken();
            return;
        }
        if (this._due() > now()) {
            this._start();              // used meanwhile
            return;
        }
        console.log(`a13-phone: relock: the lock screen dark again (${this._person ? 'left alone' : 'lit by nobody'})`);
        this._off();
    }

    _off() {
        if (this._powerKey) {
            this._powerKey.sleep('relock');
            return;
        }
        // (no powerKey.js: a13-powerkey has the key) as it does
        Main.screenShield?._maybeCancelDialog?.();
        Gio.DBus.session.call('org.gnome.Mutter.DisplayConfig', '/org/gnome/Mutter/DisplayConfig',
            'org.freedesktop.DBus.Properties', 'Set',
            new GLib.Variant('(ssv)', ['org.gnome.Mutter.DisplayConfig', 'PowerSaveMode',
                new GLib.Variant('i', 3)]),
            null, Gio.DBusCallFlags.NONE, -1, null, null);
    }
}

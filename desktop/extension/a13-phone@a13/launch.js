// SPDX-License-Identifier: GPL-2.0-or-later
// An app opens from its icon at once, and closes back into it (the
// person's choice of 2026-12-06: no opening animation, the app is there as
// soon as it is ready; before, 2026-11-30, a card grew out of the icon):
// - a tap on an app's icon (the grid, a folder, the dash, a search
//   result) still gets the icon's press and the haptic tick; the overview
//   goes at once (no 250 ms zoom), and an app that is not running yet is
//   shown by its splash: a plain surface in the windows' colour (light or
//   dark, as the style) over the work area, the app's icon in its middle.
//   It is there on the next frame after the tap.
// - The splash goes the moment the app's window has drawn its first
//   frame on the screen that is shown: no fade, no wait for the window to
//   settle. The app's new screen is switched to without GNOME's slide
//   while the splash is up (it hid the slide anyway, and held the window
//   back until the slide was over).
// - A start that takes long (Chrome, LibreOffice, Android apps: seconds on
//   the phone) gets a quiet sign after SIGN_MS: three small dots under the
//   icon that light up one after another, a step every STEP_MS (a few
//   small repaints a second, not an animation at the frame rate: the
//   starting app keeps the CPU).
// - An app that is running already gets no splash: its window is shown at
//   once, as the overview goes.
// - A swipe home (the overview coming back) takes the splash away at
//   once; so does an app that never shows a window (it quits, or only
//   sends a notification) after WAIT_S (one still starting: after
//   STUCK_S). A launcher that hands its window to an instance already
//   running (Chrome's web apps, single-instance apps) stops at once: the
//   splash waits STOPPED_MS for that window.
// - An app's window that closes while it is shown (the app quits) shrinks
//   back into the icon it was opened from, the icon showing up there as
//   the window goes; with no such icon (opened another way, or the screen
//   turned since), into the home handle.
// - Android apps (android.js): Waydroid's launcher command ends at once and
//   the app's first window (its splash) often goes a moment later, the next
//   activity's window coming in its place. The splash waits for the next
//   one (up to STUCK_S); and an Android
//   window that goes while shown, leaving its screen empty, stays as it is
//   (no shrink) until the next Android window is shown; after HOLD_MS it
//   fades out slowly (FADE_MS), and a successor that comes meanwhile just
//   takes its place. No shrink into the icon for Android windows at all: a
//   real close cannot be told from a slow switch in time. One that goes
//   from over another window (a picker, a chat back to its list) just goes,
//   as on Android. Android's keyboard window is not the app's (no splash,
//   no effect, no fade). In Waydroid's full UI mode (one window for all of
//   Android) an app's icon shows that window.
// Cheap on the phone's slow main thread: the splash is two plain actors
// that do not move; the closing window by its transforms and a
// rectangular clip.
import Clutter from 'gi://Clutter';
import GLib from 'gi://GLib';
import Meta from 'gi://Meta';
import Shell from 'gi://Shell';
import St from 'gi://St';

import * as AppDisplay from 'resource:///org/gnome/shell/ui/appDisplay.js';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import {InjectionManager} from 'resource:///org/gnome/shell/extensions/extension.js';

import * as Android from './android.js';
import {isAppWindow} from './apps.js';
import {BAR_HEIGHT, barZones} from './gestures.js';
import {Spring, animationsOn} from './unfold.js';

// the closing window into its icon: a soft spring
const SHRINK = {omega: 22, zeta: 0.92};
const SPLASH_ICON = 72;        // points: the icon in the middle of the splash
const DOT = 6;                 // points: the quiet sign's dots, and their gap
const SIGN_MS = 700;           // no window yet after this: the dots come
const STEP_MS = 350;           // the dots' step
const POLL_MS = 100;           // the time-outs' check (the window's arrival is a signal)
const NO_CARD = new Set(['a13-notifications.desktop']);  // launchers that open no window
const WAIT_S = 6;              // no window by then: the splash goes
const STUCK_S = 15;            // a window that never comes on screen: shown anyway
const SCREEN_MS = 400;         // a lost screen brought back at most this often
const STOPPED_MS = 4000;       // the launcher stopped this long ago and no window came
const GHOST_MS = 220;          // the icon a closed window went into, fading
const HANDLE_ICON = 48;        // points: the handle's stand-in for an icon
const HOLD_MS = 700;           // an Android window gone: kept this long for its successor,
const FADE_MS = 800;           // then fading out for this long (the switch: up to SWITCH_MS)
const ARRIVED_MS = 50;         // the successor shown: its first picture this long after

const now = () => GLib.get_monotonic_time() / 1000;
const lerp = (a, b, t) => a + (b - a) * t;
const clamp01 = t => Math.min(1, Math.max(0, t));

function inSession() {
    return !Main.sessionMode.isLocked && !Main.sessionMode.isGreeter &&
        Main.sessionMode.hasOverview && !Main.screenShield?.locked;
}

function dark() {
    return St.Settings.get().color_scheme === St.SystemColorScheme.PREFER_DARK;
}

// an actor's box on the stage: {x, y, w, h}
function stageRect(actor) {
    const extents = actor.get_transformed_extents();
    if (!extents)
        return null;
    const {x, y} = extents.get_top_left();
    const w = extents.get_width();
    const h = extents.get_height();
    return w > 0 && h > 0 ? {x, y, w, h} : null;
}

function workArea() {
    const area = Main.layoutManager.getWorkAreaForMonitor(Main.layoutManager.primaryIndex);
    return {x: area.x, y: area.y, w: area.width, h: area.height};
}

// the monitor's size, to tell a remembered icon from a turned screen's
function monitorKey() {
    const m = Main.layoutManager.primaryMonitor;
    return m ? `${m.width}x${m.height}` : '';
}

// GNOME's overview, going (Main.overview.hide() has begun its 250 ms
// zoom): at its end on the next frame
function overviewGoneNow() {
    const state = Main.overview._overview?.controls?._stateAdjustment;
    const transition = state?.get_transition('value');
    if (transition)
        transition.advance(transition.get_duration());
}

// The splash: the work area in the windows' colour, the app's icon in its
// middle, until the app's window is drawn.
class Card {
    constructor(motion, app) {
        this._motion = motion;
        this.app = app;
        this.android = Android.isAndroidApp(app.get_id());
        this._born = now();
        this.window = null;
        this._firstFrame = false;
        this._stoppedAt = 0;

        const to = workArea();
        this.actor = new Clutter.Actor({
            name: 'a13LaunchCard',
            // (a tap on it lands nowhere, not on what is behind)
            reactive: true,
            x: to.x,
            y: to.y,
            width: to.w,
            height: to.h,
        });
        this.actor.add_child(new St.Widget({
            style_class: dark() ? 'a13-launch-card a13-dark' : 'a13-launch-card',
            width: to.w,
            height: to.h,
        }));
        const middle = Math.round((to.h - SPLASH_ICON) / 2);
        this.actor.add_child(new St.Icon({
            gicon: app.get_icon(),
            icon_size: SPLASH_ICON,
            x: Math.round((to.w - SPLASH_ICON) / 2),
            y: middle,
        }));
        // the quiet sign, hidden until SIGN_MS
        this._dots = [];
        for (let i = 0; i < 3; i++) {
            const dot = new St.Widget({
                style_class: 'a13-launch-dot',
                width: DOT,
                height: DOT,
                x: Math.round(to.w / 2 + (i - 1) * 2 * DOT - DOT / 2),
                y: middle + SPLASH_ICON + 3 * DOT,
                visible: false,
            });
            this._dots.push(dot);
            this.actor.add_child(dot);
        }
        this._step = 0;
        this._signId = GLib.timeout_add(GLib.PRIORITY_DEFAULT, SIGN_MS, () => this._sign());
        // above the overview, below the top bar, the bottom bar, the
        // keyboard and the lock screen (the chrome)
        Main.layoutManager.uiGroup.insert_child_above(this.actor, Main.layoutManager.overviewGroup);

        this._pollId = GLib.timeout_add(GLib.PRIORITY_DEFAULT, POLL_MS, () => this._poll());
        // (what holds the window back: the overview, its screen)
        Main.overview.connectObject('hidden', () => {
            this._motion.mark(this, 'overview gone');
            this._check();
        }, this);
        global.workspace_manager.connectObject('active-workspace-changed', () => this._check(), this);
    }

    // the dots: shown SIGN_MS after the tap, then one more lit every
    // STEP_MS, and all dim again
    _sign() {
        this._signId = GLib.timeout_add(GLib.PRIORITY_DEFAULT, STEP_MS, () => {
            this._step = (this._step + 1) % 4;
            this._dots.forEach((dot, i) => (dot.opacity = i < this._step ? 255 : 70));
            return GLib.SOURCE_CONTINUE;
        });
        this._dots.forEach(dot => {
            dot.opacity = 70;
            dot.show();
        });
        return GLib.SOURCE_REMOVE;
    }

    // a new normal window while the splash is up: the app's, most likely
    // (its app id comes later on Wayland; another app's window opening
    // just then is shown the same way)
    adopt(window) {
        if (this.window || this._leaving)
            return;
        const actor = window.get_compositor_private();
        if (!actor || window.get_window_type() !== Meta.WindowType.NORMAL || window.get_transient_for() ||
            Android.isIme(window))
            return;
        // (an Android app's splash: not another app's window that says what it is)
        if (this.android && window.get_wm_class() && !Android.isAndroid(window))
            return;
        this.window = window;
        this._motion.mark(this, 'window');
        // the splash is its opening: no GNOME effect for it meanwhile (the
        // map's; the maximize's comes first, and GNOME's skipNextEffect
        // would be used up by it)
        this._motion.quiet(actor, true);
        actor.connectObject('first-frame', () => {
            this._firstFrame = true;
            this._motion.mark(this, 'first frame');
            this._check();
        }, this);
        window.connectObject('unmanaging', () => {
            this._drop();
            // (Android: its next activity's window comes in its place)
            if (this.android)
                this._motion.log(`${this.app.get_id()}: its first window went, the splash waits for the next`);
            else
                this.back('the window went');
        }, this);
    }

    _drop() {
        const actor = this.window?.get_compositor_private();
        if (actor) {
            actor.disconnectObject(this);
            this._motion.quiet(actor, false);
        }
        this.window?.disconnectObject(this);
        this.window = null;
        this._firstFrame = false;
    }

    // the window can be shown: drawn, on the screen shown, the overview
    // gone
    _ready() {
        const window = this.window;
        if (!window || !this._firstFrame || window.minimized || Main.overview.visible ||
            Main.wm._switchInProgress)
            return false;
        const workspace = window.get_workspace();
        return !workspace || workspace === global.workspace_manager.get_active_workspace() ||
            window.is_on_all_workspaces();
    }

    _check() {
        if (this._leaving)
            return;
        this._toItsScreen();
        if (this._ready())
            this._reveal();
    }

    _poll() {
        if (this._leaving)
            return GLib.SOURCE_CONTINUE;
        // (taken before its app id was known: Android's keyboard, not the app)
        if (this.window && Android.isIme(this.window))
            this._drop();
        const age = now() - this._born;
        // (times in the animations' time: slowed down for a test, too)
        const slow = St.Settings.get().slow_down_factor;
        // (Android's launcher command ends at once: its window comes later)
        if (!this.window && !this.android && this.app.state === Shell.AppState.STOPPED) {
            this._stoppedAt ||= now();
            if (now() - this._stoppedAt > STOPPED_MS * slow) {
                this.back('the app stopped');
                return GLib.SOURCE_CONTINUE;
            }
        } else {
            this._stoppedAt = 0;
        }
        // (an app still starting keeps its splash: on the phone a cold
        // start, Chrome's, takes longer than WAIT_S; STUCK_S caps it)
        if (!this.window && !this.android && age > WAIT_S * 1000 * slow &&
            this.app.state !== Shell.AppState.STARTING) {
            this.back('no window');
            return GLib.SOURCE_CONTINUE;
        }
        // never stuck: a window that does not come on screen is shown
        // anyway, and no window at all by then takes the splash away
        if (age > STUCK_S * 1000 * slow) {
            if (!this.window)
                this.back('no window yet');
            else
                this._reveal();
            return GLib.SOURCE_CONTINUE;
        }
        this._check();
        return GLib.SOURCE_CONTINUE;
    }

    // The new window went to a screen of its own (apps.js), but the
    // overview, still hiding then, scrolled back to the old screen (GNOME's
    // WorkspacesView activates the screen its scroll shows once its
    // animation is gone): the window waits there unseen, never drawn, and
    // the splash with it. Its screen is brought back, under the splash.
    // Not while the overview is up or a slide runs, and not more often
    // than every SCREEN_MS.
    _toItsScreen() {
        const window = this.window;
        if (!window || window.minimized || window.is_on_all_workspaces() ||
            Main.overview.visible || Main.wm._switchInProgress)
            return;
        const workspace = window.get_workspace();
        if (!workspace || workspace === global.workspace_manager.get_active_workspace())
            return;
        if (this._screenAt && now() - this._screenAt < SCREEN_MS)
            return;
        this._screenAt = now();
        this._motion.log(`${this.app.get_id()}: its screen ${workspace.index()} brought back`);
        workspace.activate_with_focus(window, global.get_current_time());
    }

    // the window is on the screen: the splash goes, at once
    _reveal() {
        if (this._leaving)
            return;
        this._motion.mark(this, 'shown');
        this._motion.log(`opened ${this.app.get_id()}: ${this._motion.marks(this)}`);
        this.destroy();
    }

    // no window: the splash goes, at once
    back(why) {
        if (this._leaving)
            return;
        this._motion.log(`no window (${why}): ${this.app.get_id()}: ${this._motion.marks(this)}`);
        this.destroy();
    }

    destroy() {
        if (this._destroyed)
            return;
        this._destroyed = true;
        this._leaving = true;
        for (const id of [this._pollId, this._signId]) {
            if (id)
                GLib.source_remove(id);
        }
        this._pollId = this._signId = 0;
        Main.overview.disconnectObject(this);
        global.workspace_manager.disconnectObject(this);
        this._drop();
        this.actor.destroy();
        this._motion.cardGone(this);
    }
}

export class LaunchMotion {
    constructor() {
        this._card = null;
        this._marks = new Map();         // splash -> its times, for the journal
        this._closing = new Map();       // window actor -> {spring, ghost}
        this._icons = new Map();         // app id -> {rect, key}
        this._quiet = new Set();         // window actors with no GNOME effects
        this._held = new Map();          // Android window actor gone -> its hold's timer
        this._android = Android.acquire();
        this._android.connectObject('arrived', () => this._successorShown(), this);
        this._injections = new InjectionManager();
        const motion = this;
        // (GNOME's WindowManager asks this before each effect)
        if (Main.wm) {
            this._injections.overrideMethod(Main.wm, '_shouldAnimateActor',
                shouldAnimate => function (actor, types) {
                    // (Android's keyboard: part of its app's window)
                    if (motion._quiet.has(actor) || Android.isIme(actor.meta_window))
                        return false;
                    return shouldAnimate.call(this, actor, types);
                });
        }
        // the tap on an app's icon (AppIcon: the grid, folders, the dash,
        // search results)
        this._injections.overrideMethod(AppDisplay.AppIcon.prototype, 'activate',
            activate => function (...args) {
                motion._launching(this);
                const result = activate.call(this, ...args);
                // (GNOME's activate has begun the overview's zoom out)
                if (inSession())
                    overviewGoneNow();
                return result;
            });
        // GNOME's own zoom of the icon: not with the splash (the overview
        // is gone on the next frame anyway)
        this._injections.overrideMethod(AppDisplay.AppIcon.prototype, 'animateLaunch',
            animateLaunch => function (...args) {
                if (motion._card?.app === this.app)
                    return;
                animateLaunch.call(this, ...args);
            });
        // the slide to the app's new screen (and any other window effect):
        // none under the splash (GNOME's switch-workspace handler asks
        // this before it animates)
        if (Main.wm) {
            this._injections.overrideMethod(Main.wm, '_shouldAnimate',
                shouldAnimate => function (...args) {
                    if (motion._card && !motion._card._leaving)
                        return false;
                    return shouldAnimate.call(this, ...args);
                });
        }

        global.display.connectObject(
            'window-created', (d, window) => this._card?.adopt(window),
            'window-demands-attention', (d, window) => this._noBanner(window),
            'window-marked-urgent', (d, window) => this._noBanner(window), this);
        Main.overview.connectObject('showing', () => this._card?.back('the overview'), this);
        Main.sessionMode.connectObject('updated', () => {
            if (!inSession())
                this._card?.destroy();
        }, this);
        // a turn: the card's box is the old screen's
        Main.layoutManager.connectObject('monitors-changed', () => this._card?.destroy(), this);
        global.window_manager.connectObject(
            'destroy', (wm, actor) => this._closed(actor),
            'kill-window-effects', (wm, actor) => this._closingDone(actor), this);
    }

    destroy() {
        this._injections.clear();
        global.display.disconnectObject(this);
        Main.overview.disconnectObject(this);
        Main.sessionMode.disconnectObject(this);
        Main.layoutManager.disconnectObject(this);
        global.window_manager.disconnectObject(this);
        this._card?.destroy();
        this._card = null;
        for (const actor of [...this._held.keys()])
            this._unhold(actor);
        if (this._arrivedId)
            GLib.source_remove(this._arrivedId);
        this._arrivedId = 0;
        this._android.disconnectObject(this);
        Android.release();
        for (const actor of [...this._closing.keys()])
            this._closingDone(actor);
        this._icons.clear();
        this._quiet.clear();
    }

    quiet(actor, on) {
        if (on)
            this._quiet.add(actor);
        else
            this._quiet.delete(actor);
    }

    log(text) {
        console.log(`a13-phone: launch: ${text}`);
    }

    cardGone(card) {
        if (this._card === card)
            this._card = null;
        this._marks.delete(card);
    }

    // the opening's times from the tap, for the journal: "window 412 ms,
    // first frame 980 ms, shown 996 ms"
    mark(card, what) {
        if (!this._marks.has(card))
            this._marks.set(card, []);
        this._marks.get(card).push(`${what} ${Math.round(now() - card._born)} ms`);
    }

    marks(card) {
        return (this._marks.get(card) ?? []).join(', ');
    }

    // The splash's window asked for attention (it came up on a screen that
    // is not shown: see Card._toItsScreen): GNOME's «… is ready» banner
    // would drop over the splash for a moment; the splash brings the window
    // anyway. (GNOME's handler runs first: its source is taken back here,
    // before the tray shows it.)
    _noBanner(window) {
        if (!window || this._card?.window !== window || this._card._leaving)
            return;
        for (const source of Main.messageTray.getSources()) {
            if (source._window === window)
                source.destroy();
        }
    }

    _launching(appIcon) {
        const app = appIcon.app;
        if (app)
            this._android.launched(app.get_id());
        // Waydroid's full UI mode: the app comes inside its one window,
        // which is shown (no window of its own comes)
        const fullUi = app && Android.isAndroidApp(app.get_id()) &&
            !app.get_windows().some(w => isAppWindow(w)) ? Android.fullUi() : null;
        if (fullUi) {
            this.log(`${app.get_id()}: inside Waydroid's window`);
            GLib.idle_add(GLib.PRIORITY_DEFAULT, () => {
                if (fullUi.get_compositor_private() && inSession())
                    Main.activateWindow(fullUi);
                return GLib.SOURCE_REMOVE;
            });
        }
        if (!app || !inSession())
            return;
        // where its window goes back to when it closes
        const image = appIcon.icon?.icon;
        const from = image && image.mapped ? stageRect(image) : null;
        if (from)
            this._icons.set(app.get_id(), {rect: from, key: monitorKey()});
        // launchers without a window of their own (B2's «Уведомления»: a
        // D-Bus call that shows the history page), an app already running
        // (its window is there), Waydroid's one window: no splash
        if (fullUi || NO_CARD.has(app.get_id()) || app.state === Shell.AppState.RUNNING)
            return;
        // a second tap while one starts: the new one
        this._card?.destroy();
        try {
            this._card = new Card(this, app);
        } catch (e) {
            console.warn(`a13-phone: launch: no splash: ${e.message}`);
            this._card = null;
        }
    }

    // where a closing app's window goes: the icon it was opened from, else
    // the home handle
    _target(window) {
        const app = Shell.WindowTracker.get_default().get_window_app(window);
        const known = app && this._icons.get(app.get_id());
        if (known && known.key === monitorKey())
            return {rect: known.rect, app};
        const m = Main.layoutManager.primaryMonitor;
        const size = HANDLE_ICON;
        // (the handle's middle: the work area's, in landscape too)
        const [, [from, to]] = barZones(m);
        return {
            rect: {x: (from + to - size) / 2, y: m.y + m.height - BAR_HEIGHT - size, w: size, h: size},
            app: null,
        };
    }

    // an app's window going away while shown: GNOME has begun its effect
    // (it animates only then: not in the overview, not during a gesture);
    // the window shrinks back into the icon instead
    _closed(actor) {
        const wm = Main.wm;
        const window = actor.meta_window;
        if (!wm?._destroying?.has(actor) || !window || !inSession() || !animationsOn() ||
            window.get_window_type() !== Meta.WindowType.NORMAL || !isAppWindow(window))
            return;
        // GNOME's ease stops without finishing the effect (it is no longer
        // GNOME's): it is finished here, at the end of the shrink (or the
        // hold)
        wm._destroying.delete(actor);
        actor.remove_all_transitions();
        actor.set_pivot_point(0, 0);
        actor.set_scale(1, 1);
        actor.opacity = 255;
        if (Android.isAndroid(window)) {
            this._hold(actor, window);
            return;
        }
        this._shrink(actor, window);
    }

    // An Android window gone (android.js): over another window of its
    // screen it just goes; else its picture stays until the next Android
    // window is shown (an activity switch), and fades out after HOLD_MS
    _hold(actor, window) {
        const workspace = window.get_workspace();
        const under = workspace && !window.is_on_all_workspaces() && workspace.list_windows().some(w =>
            w !== window && !w.minimized && isAppWindow(w) && w.get_compositor_private()?.visible);
        if (under) {
            global.window_manager.completed_destroy(actor);
            return;
        }
        const name = window.get_wm_class();
        const id = GLib.timeout_add(GLib.PRIORITY_DEFAULT, HOLD_MS, () => {
            this._held.set(actor, 0);
            this.log(`${name} went, no other came: it fades`);
            actor.ease({
                opacity: 0,
                duration: FADE_MS,
                mode: Clutter.AnimationMode.EASE_IN_QUAD,
                onStopped: () => this._unhold(actor),
            });
            return GLib.SOURCE_REMOVE;
        });
        this._held.set(actor, id);
    }

    // the held picture goes, under the successor's first one
    _successorShown() {
        if (this._held.size === 0 || this._arrivedId)
            return;
        this._arrivedId = GLib.timeout_add(GLib.PRIORITY_DEFAULT, ARRIVED_MS, () => {
            this._arrivedId = 0;
            for (const actor of [...this._held.keys()])
                this._unhold(actor);
            return GLib.SOURCE_REMOVE;
        });
    }

    _unhold(actor) {
        const id = this._held.get(actor);
        if (id === undefined)
            return;
        this._held.delete(actor);
        if (id)
            GLib.source_remove(id);
        actor.remove_transition('opacity');
        actor.opacity = 255;
        global.window_manager.completed_destroy(actor);
    }

    _shrink(actor, window) {
        const {rect: to, app} = this._target(window);
        const from = {x: actor.x, y: actor.y, w: Math.max(1, actor.width), h: Math.max(1, actor.height)};

        let ghost = null;
        if (app) {
            ghost = app.create_icon_texture(Math.round(to.w));
            ghost.set({x: to.x, y: to.y, width: to.w, height: to.h, opacity: 0});
            Main.layoutManager.uiGroup.insert_child_above(ghost, global.window_group);
        }
        const spring = new Spring(p => {
            // the box it shows: from the window's to the icon's; the
            // window scaled to that width, cut to that height round its
            // middle
            const x = lerp(from.x, to.x, p);
            const y = lerp(from.y, to.y, p);
            const w = Math.max(1, lerp(from.w, to.w, p));
            const h = Math.max(1, lerp(from.h, to.h, p));
            const scale = w / from.w;
            const shown = Math.min(from.h, h / scale);
            const top = (from.h - shown) / 2;
            actor.set_clip(0, top, from.w, shown);
            actor.set_scale(scale, scale);
            actor.translation_x = x - from.x;
            actor.translation_y = y - from.y - top * scale;
            actor.opacity = Math.round(255 * (1 - clamp01((p - 0.55) / 0.45)));
            if (ghost)
                ghost.opacity = Math.round(255 * clamp01((p - 0.5) / 0.4));
        });
        this._closing.set(actor, {spring, ghost});
        spring.settle(1, SHRINK, () => this._closingDone(actor), 0, p => p >= 0.995);
    }

    _closingDone(actor) {
        if (this._held.has(actor)) {
            this._unhold(actor);
            return;
        }
        const closing = this._closing.get(actor);
        if (!closing)
            return;
        this._closing.delete(actor);
        closing.spring.stop();
        const ghost = closing.ghost;
        if (ghost) {
            ghost.ease({
                opacity: 0,
                duration: GHOST_MS,
                mode: Clutter.AnimationMode.EASE_IN_QUAD,
                onStopped: () => ghost.destroy(),
            });
        }
        actor.remove_clip();
        actor.set_scale(1, 1);
        actor.translation_x = actor.translation_y = 0;
        global.window_manager.completed_destroy(actor);
    }
}

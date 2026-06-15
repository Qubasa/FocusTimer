/*
 * Copyright (c) 2023-2025 focus-timer contributors
 *
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

namespace Ft
{
    [GtkTemplate (ui = "/io/github/focustimerhq/FocusTimer/ui/overlays/screen-overlay.ui")]
    public class ScreenOverlay : Ft.Lightbox
    {
        private const uint CHALLENGE_DURATION = 60U;
        private const uint CHALLENGE_KEYCODE_MIN = 9U;
        private const uint CHALLENGE_KEYCODE_MAX = 96U;

        [GtkChild]
        private unowned Gtk.Button lock_screen_button;
        [GtkChild]
        private unowned Gtk.Stack stack;
        [GtkChild]
        private unowned Gtk.Label challenge_key_label;
        [GtkChild]
        private unowned Gtk.Label challenge_time_label;

        private Ft.LockScreen?          lock_screen;
        private Gtk.EventControllerKey? challenge_key_controller = null;
        private bool                    challenge_active = false;
        private uint                    challenge_remaining = 0;
        private bool                    challenge_holding = false;
        private uint                    challenge_keycode = 0;
        private uint                    challenge_keyval = 0;
        private uint                    challenge_held_keycode = 0;
        private uint                    challenge_source_id = 0;
        private bool                    system_shortcuts_inhibited = false;

        construct
        {
            this.lock_screen = new Ft.LockScreen ();

            this.lock_screen.bind_property ("enabled",
                                            this.lock_screen_button,
                                            "visible",
                                            GLib.BindingFlags.SYNC_CREATE);

            this.challenge_key_controller = new Gtk.EventControllerKey ();
            this.challenge_key_controller.set_propagation_phase (Gtk.PropagationPhase.CAPTURE);
            this.challenge_key_controller.key_pressed.connect (this.on_challenge_key_pressed);
            this.challenge_key_controller.key_released.connect (this.on_challenge_key_released);
            ((Gtk.Widget) this).add_controller (this.challenge_key_controller);
        }

        protected override bool handle_escape ()
        {
            if (this.challenge_active) {
                this.cancel_challenge ();
                return true;
            }

            this.request_dismiss ();
            return true;
        }

        [GtkCallback]
        private void on_lock_screen_button_clicked (Gtk.Button button)
        {
            this.lock_screen.activate ();
        }

        [GtkCallback]
        private void on_close_button_clicked (Gtk.Button button)
        {
            this.request_dismiss ();
        }

        [GtkCallback]
        private void on_challenge_cancel_button_clicked (Gtk.Button button)
        {
            this.cancel_challenge ();
        }

        private void request_dismiss ()
        {
            if (this.challenge_active) {
                return;
            }

            if (!Ft.get_settings ().get_boolean ("screen-overlay-dismiss-challenge")) {
                this.close ();
                return;
            }

            this.start_challenge ();
        }

        private void start_challenge ()
        {
            this.challenge_active = true;
            this.challenge_remaining = CHALLENGE_DURATION;
            this.challenge_holding = false;
            this.challenge_held_keycode = 0;

            this.show_contents = true;
            this.stack.visible_child_name = "challenge";

            this.pick_challenge_key ();
            this.update_challenge_labels ();

            this.challenge_source_id = GLib.Timeout.add_seconds (1, this.on_challenge_tick);
            GLib.Source.set_name_by_id (this.challenge_source_id, "Ft.ScreenOverlay.challenge");
        }

        private void finish_challenge ()
        {
            this.stop_challenge ();
            this.skip_break ();
            this.close ();
        }

        // Solving the challenge means leaving the break for good. Advancing to a
        // pomodoro ends the break so the overlay's reopen watch won't lock the
        // screen again moments later.
        private void skip_break ()
        {
            Ft.Context.set_event_source ("screen-overlay.skip-break");
            Ft.SessionManager.get_default ().advance_to_state (Ft.State.POMODORO);
        }

        private void cancel_challenge ()
        {
            this.stop_challenge ();

            this.challenge_holding = false;
            this.challenge_held_keycode = 0;
            this.challenge_key_label.remove_css_class ("wrong");

            this.stack.visible_child_name = "break";
        }

        private void stop_challenge ()
        {
            this.challenge_active = false;

            if (this.challenge_source_id != 0) {
                GLib.Source.remove (this.challenge_source_id);
                this.challenge_source_id = 0;
            }
        }

        private bool on_challenge_tick ()
        {
            if (!this.get_mapped ()) {
                this.challenge_source_id = 0;
                this.stop_challenge ();
                return GLib.Source.REMOVE;
            }

            if (!this.challenge_holding) {
                return GLib.Source.CONTINUE;
            }

            this.challenge_remaining--;

            if (this.challenge_remaining == 0) {
                this.challenge_source_id = 0;
                this.finish_challenge ();
                return GLib.Source.REMOVE;
            }

            this.update_challenge_labels ();
            return GLib.Source.CONTINUE;
        }

        private bool on_challenge_key_pressed (Gtk.EventControllerKey event_controller,
                                               uint                   keyval,
                                               uint                   keycode,
                                               Gdk.ModifierType       state)
        {
            if (!this.challenge_active) {
                return false;
            }

            if (keyval == Gdk.Key.Escape) {
                this.cancel_challenge ();
                return true;
            }

            if (is_modifier_key (keyval)) {
                return true;
            }

            // A held key emits repeated presses with the same keycode and no
            // intervening release. Treat those as the key still being held.
            if (keycode == this.challenge_held_keycode) {
                return true;
            }
            this.challenge_held_keycode = keycode;

            this.challenge_key_label.remove_css_class ("wrong");

            if (this.is_correct_key (keyval, keycode)) {
                this.challenge_holding = true;
            } else {
                this.challenge_holding = false;
                this.challenge_remaining = CHALLENGE_DURATION;
                this.challenge_key_label.add_css_class ("wrong");
                this.update_challenge_labels ();
            }

            return true;
        }

        private void on_challenge_key_released (uint             keyval,
                                                uint             keycode,
                                                Gdk.ModifierType state)
        {
            if (keycode != this.challenge_held_keycode) {
                return;
            }

            this.challenge_held_keycode = 0;

            if (this.challenge_holding) {
                this.challenge_holding = false;
                this.challenge_remaining = CHALLENGE_DURATION;
                this.update_challenge_labels ();
            }
        }

        private bool is_correct_key (uint keyval,
                                     uint keycode)
        {
            if (this.challenge_keycode != 0) {
                return keycode == this.challenge_keycode;
            }

            return Gdk.keyval_to_lower (keyval) == this.challenge_keyval;
        }

        private void pick_challenge_key ()
        {
            unowned var display = this.get_display ();

            uint[]   candidate_keycodes = {};
            string[] candidate_glyphs = {};

            for (uint keycode = CHALLENGE_KEYCODE_MIN; keycode <= CHALLENGE_KEYCODE_MAX; keycode++)
            {
                Gdk.KeymapKey[] keys;
                uint[]          keyvals;

                if (!display.map_keycode (keycode, out keys, out keyvals)) {
                    continue;
                }

                var glyph = base_glyph (keys, keyvals);
                if (glyph == null) {
                    continue;
                }

                candidate_keycodes += keycode;
                candidate_glyphs += glyph;
            }

            if (candidate_keycodes.length > 0) {
                var index = GLib.Random.int_range (0, candidate_keycodes.length);

                this.challenge_keycode = candidate_keycodes[index];
                this.challenge_keyval = 0;
                this.challenge_key_label.label = candidate_glyphs[index];
                return;
            }

            // Fallback if the keymap cannot be queried: match a Latin letter by keyval.
            var offset = GLib.Random.int_range (0, 26);

            this.challenge_keycode = 0;
            this.challenge_keyval = (uint) Gdk.Key.a + (uint) offset;
            this.challenge_key_label.label = ((char) ('A' + offset)).to_string ();
        }

        private static string? base_glyph (Gdk.KeymapKey[] keys,
                                           uint[]          keyvals)
        {
            uint keyval = 0;

            for (int i = 0; i < keys.length; i++) {
                if (keys[i].level == 0 && keys[i].group == 0) {
                    keyval = keyvals[i];
                    break;
                }
            }

            if (keyval == 0) {
                return null;
            }

            var character = (unichar) Gdk.keyval_to_unicode (keyval);
            if (character == 0 || !character.isalpha ()) {
                return null;
            }

            return character.toupper ().to_string ();
        }

        private void update_challenge_labels ()
        {
            this.challenge_time_label.label = "%02u:%02u".printf (
                                this.challenge_remaining / 60U,
                                this.challenge_remaining % 60U);
        }

        private static bool is_modifier_key (uint keyval)
        {
            switch (keyval)
            {
                case Gdk.Key.Shift_L:
                case Gdk.Key.Shift_R:
                case Gdk.Key.Control_L:
                case Gdk.Key.Control_R:
                case Gdk.Key.Alt_L:
                case Gdk.Key.Alt_R:
                case Gdk.Key.Meta_L:
                case Gdk.Key.Meta_R:
                case Gdk.Key.Super_L:
                case Gdk.Key.Super_R:
                case Gdk.Key.Hyper_L:
                case Gdk.Key.Hyper_R:
                case Gdk.Key.Caps_Lock:
                case Gdk.Key.Shift_Lock:
                case Gdk.Key.Num_Lock:
                case Gdk.Key.ISO_Level3_Shift:
                    return true;
                default:
                    return false;
            }
        }

        // The Super key, Alt+Tab and similar are system shortcuts handled by the
        // compositor before the window sees them, so a key controller cannot swallow
        // them. Inhibiting routes them to this surface instead, keeping the overlay
        // from being escaped without solving the dismiss challenge.
        private void inhibit_system_shortcuts ()
        {
            if (this.system_shortcuts_inhibited) {
                return;
            }

            var toplevel = this.get_surface () as Gdk.Toplevel;

            if (toplevel != null)
            {
                toplevel.inhibit_system_shortcuts (null);

                this.system_shortcuts_inhibited = true;
            }
        }

        private void uninhibit_system_shortcuts ()
        {
            if (!this.system_shortcuts_inhibited) {
                return;
            }

            var toplevel = this.get_surface () as Gdk.Toplevel;

            if (toplevel != null) {
                toplevel.restore_system_shortcuts ();
            }

            this.system_shortcuts_inhibited = false;
        }

        public override void map ()
        {
            base.map ();

            this.inhibit_system_shortcuts ();
        }

        public override void unmap ()
        {
            this.uninhibit_system_shortcuts ();

            base.unmap ();
        }

        public override void dispose ()
        {
            this.stop_challenge ();

            this.lock_screen = null;

            base.dispose ();
        }
    }
}

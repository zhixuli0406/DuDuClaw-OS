use std::{collections::HashMap, fmt::Write as _};

use smithay::{
    backend::input::KeyState,
    input::{
        keyboard::{xkb, KeyboardTarget, Keycode},
        Seat,
    },
    reexports::wayland_server::protocol::wl_surface::WlSurface,
    utils::SERIAL_COUNTER,
    wayland::{input_method::InputMethodKeyboardGrab, text_input::TextInputSeat},
};

use crate::DuduclawComp;

use super::protocol::{MAX_TEXT_BYTES, MAX_TEXT_SCALARS};

// Wayland subtracts 8 from XKB keycodes. Start at evdev 1 to avoid
// KEY_RESERVED, and keep the entire command inside one 9..=255 keymap.
const FIRST_KEYCODE: u32 = 9;
const _: () = assert!(FIRST_KEYCODE as usize + MAX_TEXT_SCALARS <= 256);

pub(super) fn validate_text(text: &str) -> Result<(), &'static str> {
    if text.len() > MAX_TEXT_BYTES
        || text.chars().take(MAX_TEXT_SCALARS + 1).count() > MAX_TEXT_SCALARS
    {
        return Err("text exceeds the limit of 1024 bytes or 247 Unicode scalars");
    }
    if text
        .chars()
        .any(|c| c.is_control() && !matches!(c, '\n' | '\t'))
    {
        return Err("text contains an unsupported control character");
    }
    Ok(())
}

/// Build a one-level text-only XKB map from fixed syntax and scalar values.
/// The map contains no modifier or compositor-shortcut symbols.
fn text_keymap(chars: &[char]) -> String {
    let mut map = String::from("xkb_keymap { xkb_keycodes { minimum = 9; maximum = 255;\n");
    for i in 0..chars.len() {
        writeln!(map, "<U{i:03}> = {};", FIRST_KEYCODE + i as u32).unwrap();
    }
    map.push_str(
        "}; xkb_types { type \"ONE_LEVEL\" { modifiers = None; level_name[Level1] = \"Any\"; }; };
         xkb_compatibility {}; xkb_symbols {\n",
    );
    for (i, c) in chars.iter().copied().enumerate() {
        let symbol = match c {
            '\n' => "Return".to_owned(),
            '\t' => "Tab".to_owned(),
            _ => format!("U{:04X}", c as u32),
        };
        writeln!(map, "key <U{i:03}> {{ type=\"ONE_LEVEL\", [ {symbol} ] }};").unwrap();
    }
    map.push_str("}; };");
    map
}

fn text_keycodes(text: &str) -> (Vec<char>, Vec<u32>) {
    let mut symbols = Vec::new();
    let mut codes = HashMap::new();
    let keys = text
        .chars()
        .map(|c| {
            *codes.entry(c).or_insert_with(|| {
                let code = FIRST_KEYCODE + symbols.len() as u32;
                symbols.push(c);
                code
            })
        })
        .collect();
    (symbols, keys)
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
enum TextControl {
    Return,
    Tab,
}

impl TextControl {
    fn keycode(self) -> Keycode {
        let xkb = match self {
            Self::Return => 36,
            Self::Tab => 23,
        };
        Keycode::new(xkb)
    }
}

fn text_parts(text: &str) -> impl Iterator<Item = (&str, Option<TextControl>)> {
    text.split_inclusive(['\n', '\t']).map(|part| {
        let control = match part.as_bytes().last() {
            Some(b'\n') => Some(TextControl::Return),
            Some(b'\t') => Some(TextControl::Tab),
            _ => None,
        };
        (
            &part[..part.len() - usize::from(control.is_some())],
            control,
        )
    })
}

impl DuduclawComp {
    pub(super) fn codrive_type_text(
        &mut self,
        text: &str,
        via_human: bool,
    ) -> Result<(), &'static str> {
        validate_text(text)?;
        if text.is_empty() {
            return Ok(());
        }

        let keyboard = self.agent_seat.get_keyboard().expect("agent keyboard");
        let focus = keyboard.current_focus().ok_or("no_agent_keyboard_focus")?;
        if via_human {
            return self.codrive_while_synthesizing(|this| this.commit_human_unicode(&focus, text));
        }

        if keyboard.is_grabbed() {
            return Err("agent_keyboard_grabbed");
        }
        if !text.contains(['\n', '\t']) && commit_text(&self.agent_seat, &focus, text) {
            return Ok(());
        }

        let mods = keyboard.modifier_state().serialized;
        if !keyboard.pressed_keys().is_empty()
            || mods.depressed != 0
            || mods.latched != 0
            || mods.locked != 0
            || mods.layout_effective != 0
        {
            return Err("agent_keyboard_state_busy");
        }

        let original_map = keyboard.with_xkb_state(self, |context| {
            let xkb = context.xkb().lock().unwrap();
            // Serialize while holding the lock. No keymap reference escapes.
            unsafe { xkb.keymap() }.get_as_string(xkb::KEYMAP_FORMAT_TEXT_V1)
        });
        let (symbols, keycodes) = text_keycodes(text);
        keyboard
            .set_keymap_from_string(self, text_keymap(&symbols))
            .map_err(|_| "text_keymap_failed")?;
        for code in keycodes {
            self.agent_key(code, true);
            self.agent_key(code, false);
        }
        keyboard
            .set_keymap_from_string(self, original_map)
            .map_err(|_| "agent_keymap_restore_failed")
    }

    fn commit_human_unicode(&mut self, focus: &WlSurface, text: &str) -> Result<(), &'static str> {
        if self.session_locked() || self.ime.composition_busy() {
            return Err("human_text_input_busy");
        }
        let seat = self.seat.clone();
        let keyboard = seat.get_keyboard().ok_or("no_human_keyboard")?;
        if keyboard.current_focus().as_ref() != Some(focus)
            || !active_text_input_matches(&seat, focus)
        {
            return Err("focused_target_has_no_active_human_text_input");
        }
        let ime_grab = match keyboard.with_grab(|_, grab| grab.is::<InputMethodKeyboardGrab>()) {
            Some(false) => return Err("human_keyboard_grabbed"),
            Some(true) => true,
            None => false,
        };

        if text.contains(['\n', '\t']) {
            let mods = keyboard.modifier_state().serialized;
            if !keyboard.pressed_keys().is_empty() || mods.depressed != 0 || mods.latched != 0 {
                return Err("human_keyboard_state_busy");
            }
        }

        for (segment, control) in text_parts(text) {
            if !segment.is_empty() && !commit_text(&seat, focus, segment) {
                return Err("focused_target_has_no_active_human_text_input");
            }
            if let Some(control) = control {
                for state in [KeyState::Pressed, KeyState::Released] {
                    if ime_grab {
                        // Only the two text separators may take this path.
                        // Send balanced events to the already verified focus
                        // without invoking either the IME or compositor shortcuts.
                        let serial = SERIAL_COUNTER.next_serial();
                        let time = self.start_time.elapsed().as_millis() as u32;
                        keyboard.input_intercept(self, control.keycode(), state, |this, _, key| {
                            focus.key(&seat, this, key, state, serial, time);
                        });
                    } else {
                        self.codrive_human_seat_key(
                            control.keycode().raw(),
                            state == KeyState::Pressed,
                        );
                    }
                }
            }
        }
        Ok(())
    }
}

fn active_text_input_matches(seat: &Seat<DuduclawComp>, focus: &WlSurface) -> bool {
    let mut matches = false;
    seat.text_input()
        .with_active_text_input(|_, surface| matches = surface == focus);
    matches
}

fn commit_text(seat: &Seat<DuduclawComp>, focus: &WlSurface, text: &str) -> bool {
    let handle = seat.text_input();
    let mut committed = false;
    handle.with_active_text_input(|input, surface| {
        if surface == focus {
            input.commit_string(Some(text.to_owned()));
            committed = true;
        }
    });
    if committed {
        handle.done(false);
    }
    committed
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn validates_utf8_and_rejects_controls_without_partial_delivery() {
        for text in ["", "ASCII\t\n", "\u{7e41}\u{9ad4}", "e\u{301}", "\u{1f98b}"] {
            assert_eq!(validate_text(text), Ok(()));
        }
        for text in ["valid\0trailing", "\u{001b}", "\r", "\u{007f}", "\u{0085}"] {
            assert!(validate_text(text).is_err());
        }
    }

    fn assert_keymap_round_trip(chars: &[char]) {
        let ctx = xkb::Context::new(xkb::CONTEXT_NO_FLAGS);
        let map = xkb::Keymap::new_from_string(
            &ctx,
            text_keymap(chars),
            xkb::KEYMAP_FORMAT_TEXT_V1,
            xkb::KEYMAP_COMPILE_NO_FLAGS,
        )
        .expect("generated map must compile with libxkbcommon");
        let mut state = xkb::State::new(&map);
        for (i, c) in chars.iter().enumerate() {
            let code = xkb::Keycode::new(FIRST_KEYCODE + i as u32);
            state.update_key(code, xkb::KeyDirection::Down);
            assert_eq!(state.key_get_utf8(code), c.to_string(), "scalar {c:?}");
            assert_eq!(state.serialize_mods(xkb::STATE_MODS_EFFECTIVE), 0);
            state.update_key(code, xkb::KeyDirection::Up);
        }
    }

    #[test]
    fn xkb_round_trips_mixed_text_and_literal_syntax() {
        let chars =
            "A z []\"'\\%\u{7e41}\u{9ad4}\u{4e2d}\u{6587}\u{20000}e\u{301}\u{1f98b}\u{200d}\t\n"
                .chars()
                .collect::<Vec<_>>();
        // The keyboard preserves Return semantics for newline (XKB returns CR).
        assert_keymap_round_trip(&chars[..chars.len() - 1]);
        let ctx = xkb::Context::new(xkb::CONTEXT_NO_FLAGS);
        let map = xkb::Keymap::new_from_string(
            &ctx,
            text_keymap(&['\n']),
            xkb::KEYMAP_FORMAT_TEXT_V1,
            xkb::KEYMAP_COMPILE_NO_FLAGS,
        )
        .unwrap();
        let state = xkb::State::new(&map);
        assert_eq!(
            state.key_get_one_sym(xkb::Keycode::new(FIRST_KEYCODE)),
            xkb::Keysym::new(xkb::keysyms::KEY_Return)
        );
    }

    #[test]
    fn longest_command_fits_one_keymap_and_never_emits_evdev_reserved() {
        let text = (0x4e00..0x4e00 + MAX_TEXT_SCALARS as u32)
            .map(|scalar| char::from_u32(scalar).unwrap())
            .collect::<String>();
        assert_eq!(validate_text(&text), Ok(()));
        let (symbols, keys) = text_keycodes(&text);
        assert_eq!(symbols.len(), MAX_TEXT_SCALARS);
        assert_eq!(
            keys.iter().map(|code| code - 8).collect::<Vec<_>>(),
            (1..=247).collect::<Vec<_>>()
        );
        assert_keymap_round_trip(&symbols);
        assert!(validate_text(&(text + "a")).is_err());
        assert!(validate_text(&"\u{1f98b}".repeat(257)).is_err());
    }

    #[test]
    fn repeated_scalars_reuse_their_keycodes_without_reordering() {
        let (symbols, keys) = text_keycodes("a\u{4e2d}a\u{20000}\u{4e2d}");
        assert_eq!(symbols, ['a', '\u{4e2d}', '\u{20000}']);
        assert_eq!(keys, [9, 10, 9, 11, 10]);
    }

    #[test]
    fn text_separators_keep_their_interleaved_control_key_order() {
        assert_eq!(
            text_parts("\t\u{4e2d}\n\n\u{6587}").collect::<Vec<_>>(),
            [
                ("", Some(TextControl::Tab)),
                ("\u{4e2d}", Some(TextControl::Return)),
                ("", Some(TextControl::Return)),
                ("\u{6587}", None),
            ]
        );
    }
}

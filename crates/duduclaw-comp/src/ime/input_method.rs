//! Delegate the input-method protocol to Smithay and observe composition state
//! so co-drive cannot complete or replace a human input-method transaction.

use smithay::{
    reexports::{
        wayland_protocols_misc::zwp_input_method_v2::server::{
            zwp_input_method_keyboard_grab_v2::ZwpInputMethodKeyboardGrabV2,
            zwp_input_method_manager_v2::ZwpInputMethodManagerV2,
            zwp_input_method_v2::{Request, ZwpInputMethodV2},
            zwp_input_popup_surface_v2::ZwpInputPopupSurfaceV2,
        },
        wayland_server::{
            backend::ClientId, delegate_dispatch, delegate_global_dispatch, Client, DataInit,
            Dispatch, DisplayHandle, Resource,
        },
    },
    wayland::input_method::{
        InputMethodKeyboardUserData, InputMethodManagerGlobalData, InputMethodManagerState,
        InputMethodPopupSurfaceUserData, InputMethodUserData,
    },
};

use crate::DuduclawComp;

#[derive(Default)]
pub(super) struct Composition {
    preedit: bool,
    pending: bool,
    pending_preedit: Option<bool>,
}

impl Composition {
    fn observe(&mut self, request: &Request) {
        match request {
            Request::SetPreeditString { text, .. } => {
                self.pending = true;
                self.pending_preedit = Some(!text.is_empty());
            }
            Request::CommitString { .. } | Request::DeleteSurroundingText { .. } => {
                self.pending = true;
            }
            Request::Commit { .. } => {
                // Each commit consumes the pending batch. Its default preedit is empty.
                self.preedit = self.pending_preedit.take().unwrap_or(false);
                self.pending = false;
            }
            _ => {}
        }
    }

    pub(super) fn focused_surface_left(&mut self) {
        // Focus leave clears the delivered preedit. An unfinished IME batch
        // must still be kept separate from a compositor-originated commit.
        self.preedit = false;
    }

    pub(super) fn busy(&self) -> bool {
        self.preedit || self.pending
    }
}

delegate_global_dispatch!(DuduclawComp: [ZwpInputMethodManagerV2: InputMethodManagerGlobalData] => InputMethodManagerState);
delegate_dispatch!(DuduclawComp: [ZwpInputMethodManagerV2: ()] => InputMethodManagerState);
delegate_dispatch!(DuduclawComp: [ZwpInputMethodKeyboardGrabV2: InputMethodKeyboardUserData<Self>] => InputMethodManagerState);
delegate_dispatch!(DuduclawComp: [ZwpInputPopupSurfaceV2: InputMethodPopupSurfaceUserData] => InputMethodManagerState);

type Delegate = InputMethodManagerState;

impl Dispatch<ZwpInputMethodV2, InputMethodUserData<Self>> for DuduclawComp {
    fn request(
        state: &mut Self,
        client: &Client,
        input: &ZwpInputMethodV2,
        request: Request,
        data: &InputMethodUserData<Self>,
        dh: &DisplayHandle,
        data_init: &mut DataInit<'_, Self>,
    ) {
        let id = input.id();
        let composition = state.ime.compositions.entry(id.clone()).or_default();
        composition.observe(&request);
        if !composition.busy() {
            state.ime.compositions.remove(&id);
        }
        <Delegate as Dispatch<_, _, Self>>::request(
            state, client, input, request, data, dh, data_init,
        );
    }

    fn destroyed(
        state: &mut Self,
        client: ClientId,
        input: &ZwpInputMethodV2,
        data: &InputMethodUserData<Self>,
    ) {
        state.ime.compositions.remove(&input.id());
        <Delegate as Dispatch<_, _, Self>>::destroyed(state, client, input, data);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn preedit_stays_busy_until_the_clear_is_committed() {
        let mut state = Composition::default();
        assert!(!state.busy());
        state.observe(&Request::SetPreeditString {
            text: "in progress".into(),
            cursor_begin: 0,
            cursor_end: 0,
        });
        assert!(state.busy());
        state.observe(&Request::Commit { serial: 1 });
        assert!(state.busy());
        state.observe(&Request::SetPreeditString {
            text: String::new(),
            cursor_begin: 0,
            cursor_end: 0,
        });
        assert!(state.busy());
        state.observe(&Request::Commit { serial: 2 });
        assert!(!state.busy());
    }

    #[test]
    fn commit_string_clears_a_preedit_without_an_explicit_empty_preedit() {
        let mut state = Composition::default();
        state.observe(&Request::SetPreeditString {
            text: "ni".into(),
            cursor_begin: 2,
            cursor_end: 2,
        });
        state.observe(&Request::Commit { serial: 1 });
        assert!(state.busy());

        state.observe(&Request::CommitString {
            text: "\u{4f60}".into(),
        });
        assert!(state.busy(), "the text commit has not finished");
        state.observe(&Request::Commit { serial: 2 });
        assert!(!state.busy());
    }

    #[test]
    fn focus_leave_does_not_make_an_unfinished_transaction_safe() {
        let mut state = Composition::default();
        state.observe(&Request::CommitString {
            text: "candidate".into(),
        });
        state.focused_surface_left();
        assert!(state.busy());
        state.observe(&Request::Commit { serial: 1 });
        assert!(!state.busy());
    }
}

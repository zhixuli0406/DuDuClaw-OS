// The `RuntimeAuth` step lists the five open-source CLIs bundled with
// DuDuClaw OS v1.0.0 GA first, followed by commercial CLIs that require
// online installation, and additional API-key providers.
//
// The shell is a separate workspace without a `duduclaw-core` dependency.
// Keep this table aligned with the runtime bundle (`docs/guides/ai-runtimes.md`)
// and the gateway's `accounts.add` provider ids.

use crate::i18n::Key;

/// Stable `[[accounts]]` id prefix for a credential entered in OOBE — the
/// dashboard's account list shows the result under this name, so an operator
/// can tell "the one I typed during setup" apart from anything added later.
const OOBE_ACCOUNT_PREFIX: &str = "oobe-";

/// Installation status of a provider's CLI in the v1.0.0 GA OS image.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum CliInstallKind {
    /// Pre-installed open-source CLI under `/opt/duduclaw/runtimes` and on `PATH`.
    BundledOpenSource,
    /// Proprietary/commercial CLI not bundled in v1.0.0 GA; must be installed online.
    OnlineInstallRequired,
    /// API-key provider with no CLI binary.
    ApiKeyOnly,
}

/// One row of the step's provider list.
///
/// `name` is a PRODUCT name and is deliberately never routed through
/// `crate::i18n`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) struct ProviderEntry {
    /// The `provider` value sent with `accounts.add`, and the second half of
    /// the account id (see [`account_id`]). Lowercase ASCII, stable.
    pub(crate) id: &'static str,
    /// What the row shows. Product name, verbatim.
    pub(crate) name: &'static str,
    /// The `runtime` string `auth.cli_login.start` expects, for providers
    /// whose CLI has an interactive login at all. `None` = API key only.
    /// Present does NOT mean startable on a fresh v1.0.0 GA image — see
    /// [`ProviderEntry::login_dispatchable`].
    pub(crate) login_runtime: Option<&'static str>,
    /// Whether this provider's CLI is pre-installed in the OS image or requires
    /// online installation.
    pub(crate) cli_install: CliInstallKind,
}

impl ProviderEntry {
    /// The one-line note under the row's name, derived from installation
    /// status and interactive login capability.
    pub(crate) fn note_key(&self) -> Key {
        match (self.cli_install, self.login_runtime) {
            (CliInstallKind::BundledOpenSource, Some(_)) => Key::RuntimeProviderNoteBundledLoginOrKey,
            (CliInstallKind::BundledOpenSource, None) => Key::RuntimeProviderNoteBundledKeyOnly,
            (CliInstallKind::OnlineInstallRequired, _) => Key::RuntimeProviderNoteOnlineInstallRequired,
            (CliInstallKind::ApiKeyOnly, Some(_)) => Key::RuntimeProviderNoteLoginOrKey,
            (CliInstallKind::ApiKeyOnly, None) => Key::RuntimeProviderNoteKeyOnly,
        }
    }

    /// True for commercial CLIs omitted from the v1.0.0 GA image.
    pub(crate) fn requires_online_install(&self) -> bool {
        self.cli_install == CliInstallKind::OnlineInstallRequired
    }

    /// True for the five pre-installed open-source CLIs.
    pub(crate) fn is_bundled_open_source(&self) -> bool {
        self.cli_install == CliInstallKind::BundledOpenSource
    }

    /// Can OOBE actually start an interactive CLI login for this provider on
    /// a v1.0.0 GA image? Only pre-installed open-source CLIs whose runtime id
    /// is in the gateway login allow-list are dispatchable during OOBE.
    pub(crate) fn login_dispatchable(&self) -> bool {
        !self.requires_online_install()
            && self.login_runtime.is_some_and(|r| GATEWAY_KNOWN_LOGIN_RUNTIMES.contains(&r))
    }
}

/// Offered runtime ids whose `duduclaw_core::runtime_catalog` entry carries a
/// `LoginMethod` other than `None`. `qwen` (free OAuth retired 2026-04-15) and
/// `vibe` (API key only) are absent because their catalog login is `None`.
const GATEWAY_KNOWN_LOGIN_RUNTIMES: &[&str] =
    &["codex", "kimi", "opencode", "claude", "grok", "copilot", "kiro", "cursor"];

/// Every provider the `RuntimeAuth` step offers, in render order:
/// 1. The 5 pre-installed open-source CLIs (`codex`, `qwen`, `kimi`, `opencode`, `vibe`).
/// 2. The 5 commercial CLIs not bundled in v1.0.0 GA (marked online install required).
/// 3. Additional API-key providers.
pub(crate) const PROVIDERS: &[ProviderEntry] = &[
    ProviderEntry {
        id: "openai",
        name: "Codex (OpenAI)",
        login_runtime: Some("codex"),
        cli_install: CliInstallKind::BundledOpenSource,
    },
    ProviderEntry {
        id: "qwen",
        name: "Qwen Code",
        login_runtime: None,
        cli_install: CliInstallKind::BundledOpenSource,
    },
    ProviderEntry {
        id: "kimi",
        name: "Kimi Code",
        login_runtime: Some("kimi"),
        cli_install: CliInstallKind::BundledOpenSource,
    },
    ProviderEntry {
        id: "opencode",
        name: "OpenCode",
        login_runtime: Some("opencode"),
        cli_install: CliInstallKind::BundledOpenSource,
    },
    ProviderEntry {
        id: "mistral",
        name: "Mistral Vibe",
        login_runtime: None,
        cli_install: CliInstallKind::BundledOpenSource,
    },
    ProviderEntry {
        id: "anthropic",
        name: "Claude Code (Anthropic)",
        login_runtime: Some("claude"),
        cli_install: CliInstallKind::OnlineInstallRequired,
    },
    ProviderEntry {
        id: "xai",
        name: "Grok (xAI)",
        login_runtime: Some("grok"),
        cli_install: CliInstallKind::OnlineInstallRequired,
    },
    ProviderEntry {
        id: "copilot",
        name: "GitHub Copilot CLI",
        login_runtime: Some("copilot"),
        cli_install: CliInstallKind::OnlineInstallRequired,
    },
    ProviderEntry {
        id: "kiro",
        name: "Kiro CLI",
        login_runtime: Some("kiro"),
        cli_install: CliInstallKind::OnlineInstallRequired,
    },
    ProviderEntry {
        id: "cursor",
        name: "Cursor Agent",
        login_runtime: Some("cursor"),
        cli_install: CliInstallKind::OnlineInstallRequired,
    },
    ProviderEntry {
        id: "deepseek",
        name: "DeepSeek",
        login_runtime: None,
        cli_install: CliInstallKind::ApiKeyOnly,
    },
    ProviderEntry {
        id: "minimax",
        name: "MiniMax",
        login_runtime: None,
        cli_install: CliInstallKind::ApiKeyOnly,
    },
    ProviderEntry {
        id: "zai",
        name: "Z.ai GLM",
        login_runtime: None,
        cli_install: CliInstallKind::ApiKeyOnly,
    },
    ProviderEntry {
        id: "groq",
        name: "Groq",
        login_runtime: None,
        cli_install: CliInstallKind::ApiKeyOnly,
    },
    ProviderEntry {
        id: "together",
        name: "Together AI",
        login_runtime: None,
        cli_install: CliInstallKind::ApiKeyOnly,
    },
    ProviderEntry {
        id: "openrouter",
        name: "OpenRouter",
        login_runtime: None,
        cli_install: CliInstallKind::ApiKeyOnly,
    },
];

/// Look one row up by its stable id. `None` for anything not in the table —
/// callers treat that as "no such row", never as a default provider.
pub(crate) fn find(id: &str) -> Option<&'static ProviderEntry> {
    PROVIDERS.iter().find(|p| p.id == id)
}

/// The `[[accounts]]` id an OOBE-entered key is stored under. One account
/// per provider, deterministic: re-running OOBE and re-typing the same
/// provider's key hits the SAME id, which the gateway rejects as a duplicate
/// rather than silently accumulating `oobe-anthropic-1`, `-2`, … entries the
/// operator never asked for.
pub(crate) fn account_id(provider: &str) -> String {
    format!("{OOBE_ACCOUNT_PREFIX}{provider}")
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::i18n::{t, Locale};

    const LOCALES: [Locale; 3] = [Locale::ZhTw, Locale::En, Locale::JaJp];

    #[test]
    fn every_provider_id_is_unique() {
        let mut seen = Vec::new();
        for p in PROVIDERS {
            assert!(!seen.contains(&p.id), "duplicate provider id `{}` — two rows would write the same account id", p.id);
            seen.push(p.id);
        }
        assert_eq!(seen.len(), PROVIDERS.len());
    }

    #[test]
    fn every_provider_name_is_unique_and_non_empty() {
        let mut seen: Vec<&str> = Vec::new();
        for p in PROVIDERS {
            assert!(!p.name.trim().is_empty(), "provider `{}` has no display name", p.id);
            assert!(!seen.contains(&p.name), "duplicate provider name `{}`", p.name);
            seen.push(p.name);
        }
    }

    #[test]
    fn every_provider_id_is_a_safe_lowercase_ascii_slug() {
        for p in PROVIDERS {
            assert!(
                !p.id.is_empty() && p.id.chars().all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '-'),
                "provider id `{}` is not a lowercase ascii slug",
                p.id
            );
        }
    }

    #[test]
    fn every_provider_resolves_a_non_empty_note_in_all_three_locales() {
        for p in PROVIDERS {
            for locale in LOCALES {
                let text = t(locale, p.note_key());
                assert!(!text.trim().is_empty(), "provider `{}` has no {:?} note", p.id, locale);
            }
        }
    }

    #[test]
    fn note_keys_distinguish_bundled_online_install_and_key_only_rows() {
        for locale in LOCALES {
            let bundled_login = t(locale, Key::RuntimeProviderNoteBundledLoginOrKey);
            let bundled_key = t(locale, Key::RuntimeProviderNoteBundledKeyOnly);
            let online_install = t(locale, Key::RuntimeProviderNoteOnlineInstallRequired);
            let key_only = t(locale, Key::RuntimeProviderNoteKeyOnly);
            assert_ne!(bundled_login, bundled_key);
            assert_ne!(bundled_login, online_install);
            assert_ne!(bundled_key, online_install);
            assert_ne!(online_install, key_only);
        }
    }

    #[test]
    fn first_five_rows_are_the_five_preinstalled_open_source_clis() {
        let first_five: Vec<&str> = PROVIDERS.iter().take(5).map(|p| p.id).collect();
        assert_eq!(first_five, vec!["openai", "qwen", "kimi", "opencode", "mistral"]);
        for p in PROVIDERS.iter().take(5) {
            assert!(p.is_bundled_open_source(), "`{}` must be marked bundled open source", p.id);
            assert!(!p.requires_online_install(), "`{}` must not require online install", p.id);
        }
    }

    #[test]
    fn commercial_clis_are_not_first_and_are_marked_online_install_required() {
        assert_ne!(PROVIDERS[0].id, "anthropic", "Claude Code must not be the default first row in v1.0.0 GA");
        for id in ["anthropic", "xai", "copilot", "kiro", "cursor"] {
            let entry = find(id).expect(id);
            assert!(entry.requires_online_install(), "`{id}` must require online installation");
            assert!(!entry.login_dispatchable(), "`{id}` CLI login must be blocked until installed online");
            assert_eq!(entry.note_key(), Key::RuntimeProviderNoteOnlineInstallRequired);
        }
    }

    #[test]
    fn supported_core_api_key_providers_are_offered() {
        for id in ["anthropic", "openai", "deepseek", "minimax", "groq", "together", "mistral", "openrouter", "xai", "qwen"] {
            assert!(find(id).is_some(), "OOBE has no API-key row for supported provider `{id}`");
        }
    }

    #[test]
    fn account_ids_derive_from_the_provider_id() {
        assert_eq!(account_id("anthropic"), "oobe-anthropic");
        assert_eq!(account_id("openrouter"), "oobe-openrouter");
        let mut ids: Vec<String> = PROVIDERS.iter().map(|p| account_id(p.id)).collect();
        ids.sort();
        let before = ids.len();
        ids.dedup();
        assert_eq!(ids.len(), before, "two providers derive the same account id");
    }

    #[test]
    fn the_pre_wp_c_anthropic_account_id_is_unchanged() {
        assert_eq!(account_id("anthropic"), "oobe-anthropic");
    }

    #[test]
    fn only_bundled_login_capable_open_source_clis_are_login_dispatchable() {
        for id in ["openai", "kimi", "opencode"] {
            let entry = find(id).expect(id);
            assert!(entry.login_runtime.is_some(), "`{id}` offers a login flow");
            assert!(entry.login_dispatchable(), "`{id}` must be startable in v1.0.0 GA");
        }
        for id in ["anthropic", "xai", "copilot", "kiro", "cursor", "qwen", "mistral", "deepseek", "minimax", "zai", "groq", "together", "openrouter"] {
            let entry = find(id).expect(id);
            assert!(!entry.login_dispatchable(), "`{id}` must not dispatch CLI login in OOBE");
        }
    }

    #[test]
    fn every_allow_listed_runtime_has_a_provider_row() {
        for runtime in GATEWAY_KNOWN_LOGIN_RUNTIMES {
            assert!(
                PROVIDERS.iter().any(|p| p.login_runtime == Some(runtime)),
                "allow-listed runtime `{runtime}` has no provider row"
            );
        }
    }

    #[test]
    fn find_returns_nothing_for_an_unknown_id() {
        assert!(find("").is_none());
        assert!(find("not-a-provider").is_none());
    }
}

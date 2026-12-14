use crate::utf16::prefix_table;
use harper_core::{
    Document, Span,
    linting::{LintGroup, LintKind, Suggestion as HSuggestion},
    parsers::PlainEnglish,
    spell::{Dictionary, FstDictionary, MergedDictionary, MutableDictionary},
    DictWordMetadata,
};
use std::sync::Arc;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Dialect {
    American,
    British,
    Canadian,
    Australian,
    Indian,
}

impl From<Dialect> for harper_core::Dialect {
    fn from(d: Dialect) -> Self {
        match d {
            Dialect::American => harper_core::Dialect::American,
            Dialect::British => harper_core::Dialect::British,
            Dialect::Canadian => harper_core::Dialect::Canadian,
            Dialect::Australian => harper_core::Dialect::Australian,
            Dialect::Indian => harper_core::Dialect::Indian,
        }
    }
}

#[derive(Clone, Debug)]
pub struct CheckerConfig {
    pub dialect: Dialect,
    pub disabled_rules: Vec<String>,
    pub extra_words: Vec<String>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SuggestionKind {
    Replace,
    InsertAfter,
    Remove,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Suggestion {
    pub kind: SuggestionKind,
    pub text: String,
}

#[derive(Clone, Debug)]
pub struct Finding {
    /// UTF-16 code-unit offsets into the text passed to `lint` (end exclusive).
    pub start: u32,
    pub end: u32,
    pub kind: String,
    pub message: String,
    pub suggestions: Vec<Suggestion>,
    pub rule: String,
}

pub struct Checker {
    group: LintGroup,
    #[allow(dead_code)]
    dict: Arc<MergedDictionary>,
}

fn kind_name(k: &LintKind) -> String {
    k.to_string_key()
}

impl Checker {
    pub fn new(cfg: &CheckerConfig) -> Self {
        let mut extra = MutableDictionary::new();
        extra.extend_words(
            cfg.extra_words
                .iter()
                .map(|w| (w.chars().collect::<Vec<char>>(), DictWordMetadata::default())),
        );
        let mut merged = MergedDictionary::new();
        merged.add_dictionary(FstDictionary::curated());
        if !cfg.extra_words.is_empty() {
            merged.add_dictionary(Arc::new(extra));
        }
        let dict = Arc::new(merged);
        let mut group = LintGroup::new_curated(dict.clone(), cfg.dialect.into());
        for r in &cfg.disabled_rules {
            group.config.set_rule_enabled(r, false);
        }
        Self { group, dict }
    }

    pub fn lint(&mut self, text: &str) -> Vec<Finding> {
        let doc = Document::new(text, &PlainEnglish, &*self.dict);
        let chars: Vec<char> = doc.get_source().to_vec();
        let table = prefix_table(&chars);
        let by_rule = self.group.organized_lints(&doc);
        let mut out = Vec::new();
        for (rule, lints) in by_rule {
            for l in lints {
                let Span { start, end, .. } = l.span;
                out.push(Finding {
                    start: table[start],
                    end: table[end.min(chars.len())],
                    kind: kind_name(&l.lint_kind),
                    message: l.message,
                    suggestions: l
                        .suggestions
                        .iter()
                        .map(|s| match s {
                            HSuggestion::ReplaceWith(c) => Suggestion { kind: SuggestionKind::Replace, text: c.iter().collect() },
                            HSuggestion::InsertAfter(c) => Suggestion { kind: SuggestionKind::InsertAfter, text: c.iter().collect() },
                            HSuggestion::Remove => Suggestion { kind: SuggestionKind::Remove, text: String::new() },
                        })
                        .collect(),
                    rule: rule.clone(),
                });
            }
        }
        out.sort_by_key(|f| (f.start, f.end));
        out
    }

    pub fn rule_names(&self) -> Vec<String> {
        self.group.iter_keys().map(|s| s.to_string()).collect()
    }

    pub fn rule_enabled_by_default(&self, name: &str) -> bool { self.group.config.is_rule_enabled(name) }

    pub fn rule_descriptions(&self) -> Vec<(String, String)> {
        let mut v: Vec<_> = self.group.all_descriptions().into_iter().map(|(k, d)| (k.to_string(), d.to_string())).collect();
        v.sort();
        v
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn cfg() -> CheckerConfig {
        CheckerConfig { dialect: Dialect::American, disabled_rules: vec![], extra_words: vec![] }
    }

    #[test]
    fn finds_typo_with_utf16_offsets_after_emoji() {
        let mut c = Checker::new(&cfg());
        let text = "😀 日本語 e\u{301} This is an test of teh checker.";
        let f = c.lint(text);
        let units: Vec<u16> = text.encode_utf16().collect();
        let teh = f.iter().find(|f| String::from_utf16(&units[f.start as usize..f.end as usize]).unwrap() == "teh");
        assert!(teh.is_some(), "findings: {f:#?}");
        let an = f.iter().find(|f| String::from_utf16(&units[f.start as usize..f.end as usize]).unwrap().starts_with("an"));
        assert!(an.is_some(), "findings: {f:#?}");
    }

    #[test]
    fn disabled_rule_and_extra_words() {
        let mut c = Checker::new(&cfg());
        let before = c.lint("brb in a sec");
        let mut c2 = Checker::new(&CheckerConfig { extra_words: vec!["brb".into()], ..cfg() });
        let after = c2.lint("brb in a sec");
        eprintln!("before={before:?}\nafter={after:?}");
        assert!(after.len() <= before.len());
        assert!(after.iter().all(|f| !(f.start == 0 && f.end == 3 && f.kind == "Spelling")));
    }

    #[test]
    fn disabling_rule_removes_findings() {
        let mut c = Checker::new(&cfg());
        let f = c.lint("This is an test.");
        let rules: Vec<_> = f.iter().map(|f| f.rule.clone()).collect();
        assert!(!rules.is_empty());
        let mut c2 = Checker::new(&CheckerConfig { disabled_rules: rules.clone(), ..cfg() });
        assert!(c2.lint("This is an test.").is_empty());
    }
}

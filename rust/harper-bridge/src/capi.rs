//! Hand-written C ABI. Header: include/harper_bridge.h
use crate::engine::*;
use std::ffi::{CStr, CString, c_char};
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::ptr;

pub struct HbChecker(Checker);

#[repr(C)]
pub struct HbSuggestion {
    pub kind: u32, // 0 replace, 1 insert-after, 2 remove
    pub text: *const c_char,
}

#[repr(C)]
pub struct HbFinding {
    pub start: u32,
    pub end: u32,
    pub kind: *const c_char,
    pub message: *const c_char,
    pub rule: *const c_char,
    pub suggestions: *const HbSuggestion,
    pub suggestion_count: usize,
}

pub struct HbResult {
    findings: Vec<HbFinding>,
    // keep-alive storage
    _strings: Vec<CString>,
    _suggs: Vec<Vec<HbSuggestion>>,
}

unsafe fn strs(p: *const *const c_char, n: usize) -> Vec<String> {
    (0..n)
        .map(|i| unsafe { CStr::from_ptr(*p.add(i)) }.to_string_lossy().into_owned())
        .collect()
}

fn cs(s: &str, keep: &mut Vec<CString>) -> *const c_char {
    let c = CString::new(s.replace('\0', "")).unwrap();
    let p = c.as_ptr();
    keep.push(c); // heap buffer does not move when the CString moves
    p
}

/// dialect: 0 American, 1 British, 2 Canadian, 3 Australian, 4 Indian
#[unsafe(no_mangle)]
pub unsafe extern "C" fn hb_checker_new(
    dialect: u32,
    disabled: *const *const c_char,
    disabled_count: usize,
    extra: *const *const c_char,
    extra_count: usize,
) -> *mut HbChecker {
    catch_unwind(AssertUnwindSafe(|| {
        let d = match dialect {
            1 => Dialect::British,
            2 => Dialect::Canadian,
            3 => Dialect::Australian,
            4 => Dialect::Indian,
            _ => Dialect::American,
        };
        let cfg = CheckerConfig {
            dialect: d,
            disabled_rules: unsafe { strs(disabled, disabled_count) },
            extra_words: unsafe { strs(extra, extra_count) },
        };
        Box::into_raw(Box::new(HbChecker(Checker::new(&cfg))))
    }))
    .unwrap_or(ptr::null_mut())
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn hb_checker_free(c: *mut HbChecker) {
    if !c.is_null() {
        drop(unsafe { Box::from_raw(c) });
    }
}

/// `text` is UTF-8, `len` bytes, not NUL-terminated. Returns NULL on panic/invalid UTF-8.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn hb_lint(c: *mut HbChecker, text: *const u8, len: usize) -> *mut HbResult {
    catch_unwind(AssertUnwindSafe(|| {
        let bytes = unsafe { std::slice::from_raw_parts(text, len) };
        let Ok(s) = std::str::from_utf8(bytes) else { return ptr::null_mut() };
        let found = unsafe { &mut *c }.0.lint(s);
        let mut strings = Vec::new();
        let mut suggs: Vec<Vec<HbSuggestion>> = Vec::with_capacity(found.len());
        let mut findings = Vec::with_capacity(found.len());
        for f in &found {
            let sv: Vec<HbSuggestion> = f
                .suggestions
                .iter()
                .map(|s| HbSuggestion {
                    kind: match s.kind {
                        SuggestionKind::Replace => 0,
                        SuggestionKind::InsertAfter => 1,
                        SuggestionKind::Remove => 2,
                    },
                    text: cs(&s.text, &mut strings),
                })
                .collect();
            suggs.push(sv);
            let sref = suggs.last().unwrap();
            findings.push(HbFinding {
                start: f.start,
                end: f.end,
                kind: cs(&f.kind, &mut strings),
                message: cs(&f.message, &mut strings),
                rule: cs(&f.rule, &mut strings),
                suggestions: sref.as_ptr(),
                suggestion_count: sref.len(),
            });
        }
        Box::into_raw(Box::new(HbResult { findings, _strings: strings, _suggs: suggs }))
    }))
    .unwrap_or(ptr::null_mut())
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn hb_result_count(r: *const HbResult) -> usize {
    unsafe { &*r }.findings.len()
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn hb_result_findings(r: *const HbResult) -> *const HbFinding {
    unsafe { &*r }.findings.as_ptr()
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn hb_result_free(r: *mut HbResult) {
    if !r.is_null() {
        drop(unsafe { Box::from_raw(r) });
    }
}

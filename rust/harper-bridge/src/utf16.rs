//! char (Unicode scalar) index -> UTF-16 code-unit offset conversion.

/// prefix[i] = number of UTF-16 code units before char index i. Length = chars + 1.
pub fn prefix_table(chars: &[char]) -> Vec<u32> {
    let mut t = Vec::with_capacity(chars.len() + 1);
    let mut acc = 0u32;
    t.push(0);
    for c in chars {
        acc += c.len_utf16() as u32;
        t.push(acc);
    }
    t
}

#[cfg(test)]
mod tests {
    use super::*;

    fn t(s: &str) -> (Vec<char>, Vec<u32>) {
        let c: Vec<char> = s.chars().collect();
        let p = prefix_table(&c);
        (c, p)
    }

    #[test]
    fn ascii() {
        let (_, p) = t("abc");
        assert_eq!(p, vec![0, 1, 2, 3]);
    }

    #[test]
    fn emoji_is_surrogate_pair() {
        // "a😀b": chars a,😀,b ; utf16 lengths 1,2,1
        let (c, p) = t("a😀b");
        assert_eq!(c.len(), 3);
        assert_eq!(p, vec![0, 1, 3, 4]);
        assert_eq!("a😀b".encode_utf16().count() as u32, *p.last().unwrap());
    }

    #[test]
    fn combining_marks_are_separate_scalars() {
        // e + U+0301 : 2 chars, 2 utf16 units
        let (c, p) = t("e\u{301}x");
        assert_eq!(c.len(), 3);
        assert_eq!(p, vec![0, 1, 2, 3]);
    }

    #[test]
    fn zwj_sequence() {
        // family: 👨 ZWJ 👩 ZWJ 👧 => 3 emoji (2 units each) + 2 ZWJ (1 unit) = 8
        let s = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}";
        let (c, p) = t(s);
        assert_eq!(c.len(), 5);
        assert_eq!(*p.last().unwrap(), 8);
        assert_eq!(p, vec![0, 2, 3, 5, 6, 8]);
        assert_eq!(s.encode_utf16().count(), 8);
    }

    #[test]
    fn cjk_bmp_is_one_unit_but_ext_b_is_two() {
        let (_, p) = t("日本語");
        assert_eq!(p, vec![0, 1, 2, 3]);
        // U+20BB7 (𠮷) is outside BMP
        let (c, p) = t("𠮷野家");
        assert_eq!(c.len(), 3);
        assert_eq!(p, vec![0, 2, 3, 4]);
    }

    #[test]
    fn flag_regional_indicators() {
        let s = "\u{1F1E9}\u{1F1F0}!";
        let (_, p) = t(s);
        assert_eq!(*p.last().unwrap() as usize, s.encode_utf16().count());
    }

    #[test]
    fn matches_std_for_all_prefixes() {
        let s = "Héllo 😀 wörld e\u{301} 日本 👨\u{200D}👩\u{200D}👧 end";
        let (c, p) = t(s);
        for i in 0..=c.len() {
            let sub: String = c[..i].iter().collect();
            assert_eq!(p[i] as usize, sub.encode_utf16().count(), "at {i}");
        }
    }
}

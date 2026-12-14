#ifndef HARPER_BRIDGE_H
#define HARPER_BRIDGE_H
#include <stdint.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct HbChecker HbChecker;
typedef struct HbResult HbResult;

typedef struct {
    uint32_t kind;        /* 0 replace, 1 insert-after, 2 remove */
    const char *text;     /* UTF-8, owned by the HbResult */
} HbSuggestion;

typedef struct {
    uint32_t start;       /* UTF-16 code-unit offset */
    uint32_t end;         /* exclusive */
    const char *kind;     /* LintKind key, e.g. "Spelling" */
    const char *message;
    const char *rule;     /* LintGroup rule name, e.g. "SpellCheck" */
    const HbSuggestion *suggestions;
    size_t suggestion_count;
} HbFinding;

/* dialect: 0 American, 1 British, 2 Canadian, 3 Australian, 4 Indian. Slow (cold: builds dictionary). */
HbChecker *hb_checker_new(uint32_t dialect,
                          const char *const *disabled_rules, size_t disabled_count,
                          const char *const *extra_words, size_t extra_count);
void hb_checker_free(HbChecker *c);

/* text: UTF-8 bytes (not NUL-terminated). Not thread-safe per checker. NULL on failure. */
HbResult *hb_lint(HbChecker *c, const uint8_t *text, size_t len);
size_t hb_result_count(const HbResult *r);
const HbFinding *hb_result_findings(const HbResult *r);
void hb_result_free(HbResult *r);

#ifdef __cplusplus
}
#endif
#endif

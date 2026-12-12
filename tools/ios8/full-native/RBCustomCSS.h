#ifndef RB_CUSTOM_CSS_H
#define RB_CUSTOM_CSS_H

#include <stddef.h>

enum { RBCSSMaxBytes = 8192, RBCSSMaxRules = 64 };
typedef enum {
    RBCSSFamily, RBCSSWeight, RBCSSItalic, RBCSSSize, RBCSSColor, RBCSSAlign,
    RBCSSLineHeight, RBCSSMarginTop, RBCSSMarginRight, RBCSSMarginBottom,
    RBCSSMarginLeft, RBCSSCount
} RBCSSProperty;

typedef struct {
    unsigned specified;
    unsigned relative; // em or percent, converted to a multiplier
    double values[RBCSSCount];
} RBCSSStyle;

typedef struct {
    char element[24];
    char className[64];
    RBCSSStyle style;
} RBCSSRule;

typedef struct {
    unsigned count;
    RBCSSRule rules[RBCSSMaxRules];
} RBCSSSheet;

typedef enum {
    RBCSSValid, RBCSSSizeLimit, RBCSSRuleLimit, RBCSSCommentError,
    RBCSSSelectorError, RBCSSPropertyError, RBCSSValueError, RBCSSSyntaxError
} RBCSSError;

// On error the entire sheet is discarded. line is one-based.
RBCSSError RBCSSParse(const char *source, size_t length, RBCSSSheet *sheet, unsigned *line);
RBCSSStyle RBCSSMatch(const RBCSSSheet *sheet, const char *tag, const char *classes);
void RBCSSMerge(RBCSSStyle *base, const RBCSSStyle *overlay);

#endif

#pragma once
#import <UIKit/UIKit.h>

// Use stable English UI text as gettext identifiers. Never pass a book title,
// an imported field, a user selection or a completed format string to RBL.
FOUNDATION_EXPORT NSString *const RBLocalizationDidChangeNotification;
FOUNDATION_EXPORT NSString *RBL(NSString *english);
FOUNDATION_EXPORT NSString *RBLPlural(NSString *singular, NSString *plural, NSUInteger count);
FOUNDATION_EXPORT NSLocale *RBInterfaceLocale(void);
FOUNDATION_EXPORT NSString *RBLNumber(NSNumber *value);
FOUNDATION_EXPORT NSString *RBLDate(NSDate *date);
FOUNDATION_EXPORT BOOL RBInterfaceIsRTL(void);

// Used by the build's fixed-label substitutions. Only the original label is
// translated, and a later dynamic update takes precedence over that binding.
FOUNDATION_EXPORT void RBLSet(id target, NSString *property, NSString *english);
FOUNDATION_EXPORT UIButton *RBLTrackButton(UIButton *button, NSString *title, NSString *label);
FOUNDATION_EXPORT void RBLStyleActionButton(UIButton *button, NSString *icon, NSString *title, NSString *label);
FOUNDATION_EXPORT void RBRefreshLocalizedControls(UIViewController *controller);
// Main-thread, temporary-directory check without touching the selected language.
FOUNDATION_EXPORT NSDictionary *RBLocalizationValidation(void);

@interface RBLanguageController : UITableViewController
@end

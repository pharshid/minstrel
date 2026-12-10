#import <UIKit/UIKit.h>

// Native iOS 8 visual vocabulary. Icons are drawn at the requested size and
// returned as templates, so the caller's tint and accessibility labels apply.
// Names: library, contents, appearance, more, back, forward, play, pause,
// skip-back, skip-forward, bookmark, search, close, follow, headphones,
// caption, expand, collapse, settings, download, note, moon. Unknown names
// return nil. Icon-only controls must still provide an accessibility label.
UIImage *RBReaderIcon(NSString *name, CGFloat side);
UIColor *RBReaderAccent(NSDictionary *options);
UIColor *RBReaderSecondary(NSDictionary *options);
UIColor *RBReaderSeparator(NSDictionary *options);
// Hosts still own layout: every interactive frame must be at least 44 points.
void RBStyleActionButton(UIButton *button, NSString *iconName, NSString *visibleTitle, NSString *accessibilityLabel);
// Render chrome inside a full-size touch frame rather than painting its edge.
typedef NS_ENUM(NSUInteger, RBReaderButtonStyle) {
    RBReaderButtonQuiet, RBReaderButtonChip, RBReaderButtonPrimary
};
void RBStyleInsetButton(UIButton *button, RBReaderButtonStyle style, NSDictionary *options);
void RBStyleToggleButton(UIButton *button, BOOL selected, NSDictionary *options);
UIImage *RBReaderSliderThumb(NSDictionary *options, BOOL pressed);
UIColor *RBReaderNarrationHighlight(NSDictionary *options);
void RBStyleToggleSwitch(UISwitch *toggle, NSDictionary *options);
void RBStyleNavigationController(UINavigationController *navigation);
void RBStyleTableView(UITableView *table);
void RBStyleCell(UITableViewCell *cell);

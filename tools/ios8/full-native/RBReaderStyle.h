#import <UIKit/UIKit.h>

// Use the reader theme where the background follows a book's settings.
// Classic UIKit draws the ink directly. iOS 8 uses template rendering.
// Names: library, contents, appearance, more, back, forward, play, pause,
// skip-back, skip-forward, bookmark, search, close, follow, headphones,
// caption, expand, collapse, settings, download, note, moon. Unknown names
// return nil. Icon-only controls must still provide an accessibility label.
UIImage *RBReaderIcon(NSString *name, CGFloat side);
UIImage *RBReaderIconForOptions(NSString *name, CGFloat side, NSDictionary *options);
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

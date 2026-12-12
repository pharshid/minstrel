#ifndef RB_CLASSIC_ALERT_H
#define RB_CLASSIC_ALERT_H

#ifdef RB_IOS6
#import <UIKit/UIKit.h>

// Match the controller subset used by the reader. Include this header after
// UIKit for the iOS 6 target only. The system alert classes are absent there.
typedef NS_ENUM(NSInteger, RBClassicActionStyle) {
    RBClassicActionStyleDefault, RBClassicActionStyleCancel, RBClassicActionStyleDestructive
};
typedef NS_ENUM(NSInteger, RBClassicAlertStyle) {
    RBClassicAlertStyleActionSheet, RBClassicAlertStyleAlert
};

@interface RBClassicAction : NSObject
@property(nonatomic,readonly,copy) NSString *title;
@property(nonatomic,readonly) RBClassicActionStyle style;
@property(nonatomic,getter=isEnabled) BOOL enabled;
+ (instancetype)actionWithTitle:(NSString *)title style:(RBClassicActionStyle)style
                        handler:(void (^)(RBClassicAction *action))handler;
@end

@interface RBClassicAlert : UIViewController
@property(nonatomic,readonly,copy) NSString *message;
@property(nonatomic,readonly) RBClassicAlertStyle preferredStyle;
@property(nonatomic,readonly,copy) NSArray *actions;
@property(nonatomic,readonly,copy) NSArray *textFields;
+ (instancetype)alertControllerWithTitle:(NSString *)title message:(NSString *)message
                         preferredStyle:(RBClassicAlertStyle)style;
- (void)addAction:(RBClassicAction *)action;
- (void)addTextFieldWithConfigurationHandler:(void (^)(UITextField *field))configure;
@end

#define UIAlertAction                     RBClassicAction
#define UIAlertActionStyle                RBClassicActionStyle
#define UIAlertActionStyleDefault         RBClassicActionStyleDefault
#define UIAlertActionStyleCancel          RBClassicActionStyleCancel
#define UIAlertActionStyleDestructive     RBClassicActionStyleDestructive
#define UIAlertController                 RBClassicAlert
#define UIAlertControllerStyle            RBClassicAlertStyle
#define UIAlertControllerStyleAlert       RBClassicAlertStyleAlert
#define UIAlertControllerStyleActionSheet RBClassicAlertStyleActionSheet
#endif
#endif

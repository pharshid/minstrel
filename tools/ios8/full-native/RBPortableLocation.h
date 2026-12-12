#import <Foundation/Foundation.h>
@class RBTextAudit, RBPublicationModel;
NSString *RBEditionDigest(NSString *path,NSString *identity);
NSDictionary *RBPortableLocations(RBTextAudit *publication,RBPublicationModel *model,NSDictionary *position,NSDictionary *rendered);
BOOL RBEquivalentLocations(NSDictionary *a,NSDictionary *b);
NSDictionary *RBRestoreOneAnchor(NSDictionary *current,NSDictionary *incoming,BOOL audio);
BOOL RBStageRestore(NSString *book,NSDictionary *target,NSDictionary *locator);
void RBReconcileRestore(NSString *book,NSDictionary *current);
NSDictionary *RBPortableValidation(void);

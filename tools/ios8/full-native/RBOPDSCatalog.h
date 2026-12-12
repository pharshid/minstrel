#import <Foundation/Foundation.h>
#import "RBOPDSCore.h"
// Returned rows contain title, URL (NSURL), kind (RBOPDSKind) and type.
// Only credential-free HTTP(S) URLs escape these functions.
NSURL *RBOPDSURL(NSString *reference,NSURL *base);
NSURL *RBOPDSExpandSearch(NSString *pattern,NSURL *base,NSString *terms);
NSDictionary *RBOPDSParseCatalog(NSData *data,NSURL *source,NSError **error);
NSString *RBOPDSFormatName(RBOPDSKind kind);
NSString *RBOPDSFileExtension(RBOPDSKind kind);
NSString *RBOPDSEPUBPackagePath(NSData *container);
BOOL RBOPDSIsPackageDocument(NSData *package);
BOOL RBOPDSValidateDownload(NSString *path,RBOPDSKind kind,NSError **error);
// Device-only, offline checks; no network request or real library mutation.
NSDictionary *RBOPDSNativeValidation(void);

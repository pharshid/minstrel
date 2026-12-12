#import <Foundation/Foundation.h>

// Snapshots carry a UUID revision, a v2 study export and an array of explicitly
// deleted stable IDs. A missing side or missing row does not imply deletion.
// The result is a preview only. Callers must get approval before publishing.
NSDictionary *RBStudyMerge(NSDictionary *base,NSDictionary *local,NSDictionary *remote,
                           BOOL preferLocal,NSError **error);
NSDictionary *RBStudyMergeValidation(void);

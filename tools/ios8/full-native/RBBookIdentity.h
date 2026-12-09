#import <Foundation/Foundation.h>

// Persistent reader identity for the two local-library roots on the
// iPad's internal data volume. A boot-specific st_dev is not durable.
// Archive/cache fingerprints deliberately retain st_dev.
NSString *RBStableBookKey(NSString *legacyOrStableKey);

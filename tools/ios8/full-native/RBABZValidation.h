#import <Foundation/Foundation.h>
// Call from the main thread or another worker, never from RBABZWorker itself.
// directory contains files produced by tests/make-abz-fixtures.py.
NSDictionary *RBRunABZValidation(NSString *directory);

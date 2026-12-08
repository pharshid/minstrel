#import <Foundation/Foundation.h>

// Store-compatible v2 snapshot. Legacy chapter/textAnchor remain the manual
// reading anchor; fragment/resource/cue/offset belong to listeningChapter.
// A legacy row has both anchors in chapter. An empty resource means no audio.
NSDictionary *RBValidatedReadingPosition(NSDictionary *position,NSError **error);

// Main-thread state only: the host performs navigation and audio commands.
// Recording one anchor never changes the other anchor or the selected mode.
@interface RBReadingPositionCoordinator : NSObject
- (instancetype)initWithSnapshot:(NSDictionary *)snapshot defaultChapter:(NSString *)chapter;
@property(nonatomic,readonly) NSDictionary *readingPosition;
@property(nonatomic,readonly) NSDictionary *listeningPosition;
@property(nonatomic,readonly) NSDictionary *snapshot;
@property(nonatomic) BOOL followsPlayback;
@property(nonatomic,readonly) NSString *resumeMode; // "reading" or "listening"
- (BOOL)recordReadingChapter:(NSString *)chapter textAnchor:(NSUInteger)anchor;
- (BOOL)recordListeningChapter:(NSString *)chapter cueIndex:(NSUInteger)index cue:(NSDictionary *)cue offset:(double)offset textAnchor:(NSUInteger)anchor;
// Reading disables follow and leaves audio untouched. Listening enables follow.
// Return nil when that kind of position does not exist. No playback is started.
- (NSDictionary *)resumeReading;
- (NSDictionary *)resumeListening;
@end

#import <Foundation/Foundation.h>

// Local files only. Call on the library or playback worker queue.
// Returns available title, artist, album, albumArtist, genre, track, disc
// strings and a small JPEG artwork NSData. Missing fields are omitted.
NSDictionary *RBID3Metadata(NSString *path);

// Worker-only validation using generated files in a disposable directory.
NSDictionary *RBID3Validation(void);

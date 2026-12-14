#ifndef RB_STORYTELLER_JOURNAL_H
#define RB_STORYTELLER_JOURNAL_H

#include "RBStorytellerCore.h"
#include <sqlite3.h>
#include <stdint.h>

// Dedicated private Application Support database, never the reading store.
// The caller owns a serialized SQLite connection, creates its private
// directory/file, verifies the canonical account/book and edition digests,
// and verifies the local intent and rendered locator before staging.
// No token, password, URL, text quote or arbitrary JSON payload is accepted.
enum { RBSTJournalMaxPending=128, RBSTJournalFragmentLimit=4096 };
typedef enum {RBSTJournalReading=1,RBSTJournalListening} RBSTJournalAnchor;
typedef enum {RBSTJournalStaged=0,RBSTJournalMayHaveSent=1} RBSTJournalPhase;
typedef struct {
    char scope[65];    // hash of canonical origin, account, book (not edition)
    char edition[65];  // hash of exact authenticated edition binding
    char intent[65];   // hash of the committed eligible local intent
    char operation[37]; // canonical UUID; immutable
    RBSTJournalAnchor anchor;
    int64_t timestamp; // original action, Unix milliseconds
    char href[RBSTHrefLimit+1]; // canonical encoded member, fixed XHTML type
    char fragment[RBSTJournalFragmentLimit+1]; // one verified narrated sentence
    RBSTRemoteState reviewedState;
    int64_t reviewedTimestamp;
    // Whole validated remote locator digest, not a normalized sentence hash.
    // Empty when a verified read returned 404.
    char reviewedLocator[65];
    RBSTJournalPhase phase; // only mutable field; monotonic
} RBSTJournalRecord;

typedef enum {
    RBSTJournalError=0, RBSTJournalOK, RBSTJournalMissing,
    RBSTJournalInvalid, RBSTJournalConflict, RBSTJournalFull,
    RBSTJournalUnchanged
} RBSTJournalResult;

// Initialize only an empty dedicated database or reopen schema version 1.
// Rollback journal and FULL synchronous commits. Does not open any file.
RBSTJournalResult RBSTJournalInitialize(sqlite3 *db);
// No replacement or eviction. A repeated identical staged operation is
// unchanged, including if its dispatch marker is already committed.
RBSTJournalResult RBSTJournalStage(sqlite3 *db,const RBSTJournalRecord *record);
RBSTJournalResult RBSTJournalLoad(sqlite3 *db,const char *scope,RBSTJournalRecord *out);
// Must succeed before a transport may send. Recheck all immutable fields;
// if already marked, the caller still needs a fresh verified recovery decision.
RBSTJournalResult RBSTJournalMarkDispatch(sqlite3 *db,const RBSTJournalRecord *record);
// Delete only the exact pending operation after its verified acknowledgement
// or a new explicit decision to abandon it. An acknowledgement requires the
// committed dispatch marker. Never use a failed GET as an acknowledgement.
RBSTJournalResult RBSTJournalFinish(sqlite3 *db,const RBSTJournalRecord *record,
                                  bool verifiedAcknowledgement,bool explicitAbandon);

#endif

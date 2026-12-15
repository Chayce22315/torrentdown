// Objective-C interface to libtorrent. Pure Objective-C so Swift can import it
// through the bridging header; the C++ lives in TDSession.mm.

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSErrorDomain const TDSessionErrorDomain;

typedef NS_ENUM(NSInteger, TDTorrentState) {
    TDTorrentStateUnknown = 0,
    TDTorrentStateCheckingFiles,
    TDTorrentStateDownloadingMetadata,
    TDTorrentStateDownloading,
    TDTorrentStateFinished,
    TDTorrentStateSeeding,
    TDTorrentStateCheckingResumeData,
};

typedef NS_ENUM(NSInteger, TDEventKind) {
    TDEventKindAdded = 0,
    TDEventKindMetadataReceived,
    TDEventKindFinished,
    TDEventKindPaused,
    TDEventKindResumed,
    TDEventKindRemoved,
    TDEventKindTorrentError,
    TDEventKindFileError,
    TDEventKindTrackerError,
    TDEventKindResumeData,
    TDEventKindListenFailed,
};

@interface TDTorrentStatus : NSObject
@property (nonatomic, copy) NSString *infoHash;
@property (nonatomic, copy) NSString *name;
@property (nonatomic) TDTorrentState state;
@property (nonatomic) BOOL paused;
@property (nonatomic) BOOL hasMetadata;
@property (nonatomic) BOOL finished;
@property (nonatomic) BOOL seeding;
@property (nonatomic) double progress;
@property (nonatomic) int64_t downloadRate;
@property (nonatomic) int64_t uploadRate;
@property (nonatomic) int64_t totalDownloaded;
@property (nonatomic) int64_t totalUploaded;
@property (nonatomic) int64_t totalWanted;
@property (nonatomic) int64_t totalWantedDone;
@property (nonatomic) int64_t totalSize;
@property (nonatomic) int numPeers;
@property (nonatomic) int numSeeds;
@property (nonatomic) int listPeers;
@property (nonatomic) int listSeeds;
@property (nonatomic) int swarmComplete;
@property (nonatomic) int swarmIncomplete;
@property (nonatomic, copy, nullable) NSString *errorMessage;
@property (nonatomic, copy, nullable) NSString *currentTracker;
@end

@interface TDFileEntry : NSObject
@property (nonatomic) NSInteger index;
@property (nonatomic, copy) NSString *path;
@property (nonatomic) int64_t size;
@property (nonatomic) int64_t downloaded;
@property (nonatomic) NSInteger priority;
@property (nonatomic) BOOL padding;
@end

@interface TDTrackerEntry : NSObject
@property (nonatomic, copy) NSString *url;
@property (nonatomic) NSInteger tier;
@property (nonatomic) BOOL working;
@property (nonatomic) BOOL updating;
@property (nonatomic) BOOL contacted;
@property (nonatomic) BOOL failed;
@property (nonatomic, copy, nullable) NSString *message;
@property (nonatomic) NSInteger scrapeComplete;
@property (nonatomic) NSInteger scrapeIncomplete;
@end

@interface TDTorrentInfo : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy, nullable) NSString *infoHashV1;
@property (nonatomic, copy, nullable) NSString *infoHashV2;
@property (nonatomic, copy) NSArray<TDFileEntry *> *files;
@property (nonatomic, copy) NSArray<NSString *> *trackers;
@property (nonatomic, copy) NSArray<NSString *> *webSeeds;
@property (nonatomic) BOOL isPrivate;
@property (nonatomic, copy, nullable) NSString *comment;
@property (nonatomic, copy, nullable) NSString *creator;
@property (nonatomic, copy, nullable) NSDate *creationDate;
@property (nonatomic) int64_t pieceLength;
@property (nonatomic) NSInteger pieceCount;
@end

@interface TDEvent : NSObject
@property (nonatomic) TDEventKind kind;
@property (nonatomic, copy) NSString *infoHash;
@property (nonatomic, copy, nullable) NSString *message;
@property (nonatomic, copy, nullable) NSString *url;
@property (nonatomic, copy, nullable) NSData *data;
@end

@interface TDSessionSettings : NSObject
@property (nonatomic) int downloadRateLimit;
@property (nonatomic) int uploadRateLimit;
@property (nonatomic) BOOL enableDHT;
@property (nonatomic) BOOL enableLSD;
@property (nonatomic) BOOL enableUPnP;
@property (nonatomic) BOOL enableNATPMP;
@property (nonatomic) int listenPort;
@property (nonatomic) BOOL announceToAllTrackers;
@property (nonatomic, copy) NSString *userAgent;
@end

@interface TDAddParams : NSObject
@property (nonatomic, copy, nullable) NSString *magnetURI;
@property (nonatomic, copy, nullable) NSData *torrentData;
@property (nonatomic, copy, nullable) NSData *resumeData;
@property (nonatomic, copy) NSString *savePath;
@property (nonatomic, copy, nullable) NSArray<NSNumber *> *filePriorities;
@property (nonatomic, copy, nullable) NSArray<NSString *> *trackers;
@property (nonatomic) BOOL startPaused;
@property (nonatomic) BOOL metadataOnly;
@property (nonatomic) int downloadLimit;
@property (nonatomic) int uploadLimit;
@end

/// Thread-safe wrapper around a libtorrent session.
@interface TDSession : NSObject

/// NO when the app was built without libtorrent (see scripts/build-libtorrent.sh).
@property (class, nonatomic, readonly) BOOL isAvailable;
@property (class, nonatomic, readonly) NSString *libraryVersion;

+ (nullable TDTorrentInfo *)inspectTorrentData:(NSData *)data error:(NSError **)error NS_SWIFT_NAME(inspectTorrent(data:));

- (nullable instancetype)initWithSettings:(TDSessionSettings *)settings
                                stateData:(nullable NSData *)stateData
                                    error:(NSError **)error NS_DESIGNATED_INITIALIZER NS_SWIFT_NAME(init(settings:stateData:));
- (instancetype)init NS_UNAVAILABLE;

- (void)applySettings:(TDSessionSettings *)settings NS_SWIFT_NAME(apply(settings:));
- (void)setSessionPaused:(BOOL)paused NS_SWIFT_NAME(setSessionPaused(_:));
- (nullable NSData *)sessionStateData NS_SWIFT_NAME(sessionStateData());
- (void)shutdown NS_SWIFT_NAME(shutdown());

- (nullable NSString *)addTorrent:(TDAddParams *)params error:(NSError **)error NS_SWIFT_NAME(addTorrent(_:));
- (void)removeTorrent:(NSString *)infoHash deleteFiles:(BOOL)deleteFiles NS_SWIFT_NAME(removeTorrent(_:deleteFiles:));
- (void)pauseTorrent:(NSString *)infoHash NS_SWIFT_NAME(pauseTorrent(_:));
- (void)resumeTorrent:(NSString *)infoHash NS_SWIFT_NAME(resumeTorrent(_:));
- (void)setFilePriorities:(NSArray<NSNumber *> *)priorities forTorrent:(NSString *)infoHash NS_SWIFT_NAME(setFilePriorities(_:forTorrent:));
- (void)setDownloadLimit:(int)downloadLimit uploadLimit:(int)uploadLimit forTorrent:(NSString *)infoHash NS_SWIFT_NAME(setLimits(download:upload:forTorrent:));

- (NSArray<TDTorrentStatus *> *)allStatuses NS_SWIFT_NAME(allStatuses());
- (NSArray<TDFileEntry *> *)filesForTorrent:(NSString *)infoHash NS_SWIFT_NAME(files(forTorrent:));
- (NSArray<TDTrackerEntry *> *)trackersForTorrent:(NSString *)infoHash NS_SWIFT_NAME(trackers(forTorrent:));
- (void)replaceTrackers:(NSArray<NSString *> *)urls forTorrent:(NSString *)infoHash NS_SWIFT_NAME(replaceTrackers(_:forTorrent:));
- (void)forceReannounce:(NSString *)infoHash NS_SWIFT_NAME(forceReannounce(_:));
- (nullable TDTorrentInfo *)infoForTorrent:(NSString *)infoHash NS_SWIFT_NAME(info(forTorrent:));
- (nullable NSData *)torrentFileForTorrent:(NSString *)infoHash NS_SWIFT_NAME(torrentFile(forTorrent:));

- (void)requestResumeData NS_SWIFT_NAME(requestResumeData());
- (NSArray<TDEvent *> *)popEvents NS_SWIFT_NAME(popEvents());

@end

NS_ASSUME_NONNULL_END

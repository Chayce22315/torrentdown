// Apple's AssertMacros.h defines check()/verify() macros that clash with Boost.
#define __ASSERT_MACROS_DEFINE_VERSIONS_WITHOUT_UNDERSCORES 0

// C++ headers come before any Objective-C headers to avoid macro clashes.
#if defined(TD_HAS_LIBTORRENT) && __has_include(<libtorrent/session.hpp>)
#define TD_LIBTORRENT_ENABLED 1

#include <libtorrent/add_torrent_params.hpp>
#include <libtorrent/alert_types.hpp>
#include <libtorrent/announce_entry.hpp>
#include <libtorrent/bencode.hpp>
#include <libtorrent/create_torrent.hpp>
#include <libtorrent/error_code.hpp>
#include <libtorrent/fingerprint.hpp>
#include <libtorrent/info_hash.hpp>
#include <libtorrent/magnet_uri.hpp>
#include <libtorrent/read_resume_data.hpp>
#include <libtorrent/session.hpp>
#include <libtorrent/session_params.hpp>
#include <libtorrent/settings_pack.hpp>
#include <libtorrent/torrent_handle.hpp>
#include <libtorrent/torrent_info.hpp>
#include <libtorrent/torrent_status.hpp>
#include <libtorrent/version.hpp>
#include <libtorrent/write_resume_data.hpp>

#include <algorithm>
#include <exception>
#include <iterator>
#include <memory>
#include <mutex>
#include <string>
#include <unordered_map>
#include <vector>
#else
#define TD_LIBTORRENT_ENABLED 0
#endif

#import "TDSession.h"

NSErrorDomain const TDSessionErrorDomain = @"TDSessionErrorDomain";

typedef NS_ENUM(NSInteger, TDErrorCode) {
    TDErrorUnavailable = 1,
    TDErrorInvalidInput = 2,
    TDErrorDuplicate = 3,
    TDErrorEngine = 4,
};

static NSError *TDMakeError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:TDSessionErrorDomain code:code
                           userInfo:@{NSLocalizedDescriptionKey: message ?: @"Unknown error"}];
}

@implementation TDTorrentStatus
@end
@implementation TDFileEntry
@end
@implementation TDTrackerEntry
@end
@implementation TDTorrentInfo
@end
@implementation TDEvent
@end

@implementation TDSessionSettings
- (instancetype)init {
    if ((self = [super init])) {
        _enableDHT = YES;
        _listenPort = 6881;
        _announceToAllTrackers = YES;
        _userAgent = @"torrentdown/1.0";
    }
    return self;
}
@end

@implementation TDAddParams
- (instancetype)init {
    if ((self = [super init])) {
        _savePath = @"";
    }
    return self;
}
@end

#if TD_LIBTORRENT_ENABLED

namespace {

template <typename Hash>
std::string toHex(Hash const& hash) {
    static char const digits[] = "0123456789abcdef";
    auto const* bytes = reinterpret_cast<unsigned char const*>(hash.data());
    std::string out;
    out.reserve(hash.size() * 2);
    for (std::size_t i = 0; i < hash.size(); ++i) {
        out.push_back(digits[bytes[i] >> 4]);
        out.push_back(digits[bytes[i] & 0x0F]);
    }
    return out;
}

std::string keyFor(lt::info_hash_t const& ih) {
    return toHex(ih.get_best());
}

NSString *ns(std::string const& s) {
    NSString *r = [[NSString alloc] initWithBytes:s.data() length:s.size() encoding:NSUTF8StringEncoding];
    if (r) return r;
    r = [[NSString alloc] initWithBytes:s.data() length:s.size() encoding:NSISOLatin1StringEncoding];
    return r ?: @"";
}

NSString *nsOrNil(std::string const& s) {
    return s.empty() ? nil : ns(s);
}

std::string str(NSString *s) {
    if (!s) return std::string();
    char const* c = s.UTF8String;
    return c ? std::string(c) : std::string();
}

lt::span<char const> spanOf(NSData *data) {
    return lt::span<char const>(static_cast<char const*>(data.bytes), static_cast<std::ptrdiff_t>(data.length));
}

lt::settings_pack makePack(TDSessionSettings *s) {
    lt::settings_pack p;
    p.set_int(lt::settings_pack::alert_mask,
              lt::alert_category::error | lt::alert_category::status | lt::alert_category::storage
                  | lt::alert_category::tracker);
    p.set_int(lt::settings_pack::download_rate_limit, std::max(0, s.downloadRateLimit));
    p.set_int(lt::settings_pack::upload_rate_limit, std::max(0, s.uploadRateLimit));
    p.set_bool(lt::settings_pack::enable_dht, s.enableDHT);
    p.set_bool(lt::settings_pack::enable_lsd, s.enableLSD);
    p.set_bool(lt::settings_pack::enable_upnp, s.enableUPnP);
    p.set_bool(lt::settings_pack::enable_natpmp, s.enableNATPMP);
    p.set_bool(lt::settings_pack::announce_to_all_trackers, s.announceToAllTrackers);
    p.set_bool(lt::settings_pack::announce_to_all_tiers, s.announceToAllTrackers);
    int port = s.listenPort;
    if (port < 0 || port > 65535) port = 6881;
    std::string const ports = std::to_string(port);
    p.set_str(lt::settings_pack::listen_interfaces, "0.0.0.0:" + ports + ",[::]:" + ports);
    p.set_str(lt::settings_pack::user_agent, str(s.userAgent) + " libtorrent/" + lt::version());
    p.set_str(lt::settings_pack::peer_fingerprint, lt::generate_fingerprint("TD", 1, 0, 0, 0));
    return p;
}

TDFileEntry *makeFile(lt::file_storage const& fs, lt::file_index_t i, std::int64_t downloaded, int priority) {
    TDFileEntry *e = [TDFileEntry new];
    e.index = static_cast<int>(i);
    e.path = ns(fs.file_path(i));
    e.size = fs.file_size(i);
    e.padding = fs.pad_file_at(i);
    e.downloaded = downloaded;
    e.priority = priority;
    return e;
}

TDTorrentInfo *makeInfo(lt::torrent_info const& ti) {
    TDTorrentInfo *info = [TDTorrentInfo new];
    info.name = ns(ti.name());
    lt::info_hash_t const ih = ti.info_hashes();
    if (ih.has_v1()) info.infoHashV1 = ns(toHex(ih.v1));
    if (ih.has_v2()) info.infoHashV2 = ns(toHex(ih.v2));

    lt::file_storage const& fs = ti.files();
    NSMutableArray<TDFileEntry *> *files = [NSMutableArray arrayWithCapacity:static_cast<NSUInteger>(fs.num_files())];
    for (lt::file_index_t i : fs.file_range()) {
        [files addObject:makeFile(fs, i, 0, 4)];
    }
    info.files = files;

    NSMutableArray<NSString *> *trackers = [NSMutableArray array];
    for (lt::announce_entry const& ae : ti.trackers()) [trackers addObject:ns(ae.url)];
    info.trackers = trackers;

    NSMutableArray<NSString *> *seeds = [NSMutableArray array];
    for (lt::web_seed_entry const& ws : ti.web_seeds()) [seeds addObject:ns(ws.url)];
    info.webSeeds = seeds;

    info.isPrivate = ti.priv();
    info.comment = nsOrNil(ti.comment());
    info.creator = nsOrNil(ti.creator());
    if (ti.creation_date() > 0) {
        info.creationDate = [NSDate dateWithTimeIntervalSince1970:static_cast<NSTimeInterval>(ti.creation_date())];
    }
    info.pieceLength = ti.piece_length();
    info.pieceCount = ti.num_pieces();
    return info;
}

TDTorrentState mapState(lt::torrent_status::state_t state) {
    switch (state) {
        case lt::torrent_status::checking_files: return TDTorrentStateCheckingFiles;
        case lt::torrent_status::downloading_metadata: return TDTorrentStateDownloadingMetadata;
        case lt::torrent_status::downloading: return TDTorrentStateDownloading;
        case lt::torrent_status::finished: return TDTorrentStateFinished;
        case lt::torrent_status::seeding: return TDTorrentStateSeeding;
        case lt::torrent_status::checking_resume_data: return TDTorrentStateCheckingResumeData;
        default: return TDTorrentStateUnknown;
    }
}

std::vector<lt::download_priority_t> toPriorities(NSArray<NSNumber *> *values) {
    std::vector<lt::download_priority_t> out;
    out.reserve(values.count);
    for (NSNumber *n in values) {
        int v = std::clamp(n.intValue, 0, 7);
        out.push_back(lt::download_priority_t(static_cast<std::uint8_t>(v)));
    }
    return out;
}

std::vector<lt::announce_entry> toTrackers(NSArray<NSString *> *urls) {
    std::vector<lt::announce_entry> list;
    for (NSString *u in urls) {
        lt::announce_entry ae(str(u));
        ae.tier = 0;
        list.push_back(ae);
    }
    return list;
}

TDEvent *makeEvent(TDEventKind kind, std::string const& hash) {
    TDEvent *e = [TDEvent new];
    e.kind = kind;
    e.infoHash = ns(hash);
    return e;
}

} // namespace

@implementation TDSession {
    std::unique_ptr<lt::session> _session;
    std::unordered_map<std::string, lt::torrent_handle> _handles;
    std::mutex _mutex;
    std::mutex _alertMutex;
}

+ (BOOL)isAvailable {
    return YES;
}

+ (NSString *)libraryVersion {
    return @(lt::version());
}

+ (nullable TDTorrentInfo *)inspectTorrentData:(NSData *)data error:(NSError **)error {
    try {
        lt::error_code ec;
        lt::torrent_info ti(spanOf(data), ec, lt::from_span);
        if (ec) {
            if (error) *error = TDMakeError(TDErrorInvalidInput, ns(ec.message()));
            return nil;
        }
        return makeInfo(ti);
    } catch (std::exception const& ex) {
        if (error) *error = TDMakeError(TDErrorInvalidInput, @(ex.what()));
        return nil;
    }
}

- (nullable instancetype)initWithSettings:(TDSessionSettings *)settings
                                stateData:(nullable NSData *)stateData
                                    error:(NSError **)error {
    if ((self = [super init])) {
        try {
            lt::session_params params;
            if (stateData.length > 0) {
                try {
                    params = lt::read_session_params(spanOf(stateData), lt::session::save_dht_state);
                } catch (...) {
                    params = lt::session_params();
                }
            }
            params.settings = makePack(settings);
            _session = std::make_unique<lt::session>(std::move(params));
        } catch (std::exception const& ex) {
            if (error) *error = TDMakeError(TDErrorEngine, @(ex.what()));
            return nil;
        }
    }
    return self;
}

- (void)dealloc {
    [self shutdown];
}

- (lt::torrent_handle)handleFor:(NSString *)infoHash {
    std::lock_guard<std::mutex> lock(_mutex);
    auto it = _handles.find(str(infoHash));
    return it == _handles.end() ? lt::torrent_handle() : it->second;
}

- (void)applySettings:(TDSessionSettings *)settings {
    std::lock_guard<std::mutex> lock(_mutex);
    if (!_session) return;
    try { _session->apply_settings(makePack(settings)); } catch (...) {}
}

- (void)setSessionPaused:(BOOL)paused {
    std::lock_guard<std::mutex> lock(_mutex);
    if (!_session) return;
    try {
        if (paused) _session->pause();
        else _session->resume();
    } catch (...) {}
}

- (nullable NSData *)sessionStateData {
    std::lock_guard<std::mutex> lock(_mutex);
    if (!_session) return nil;
    try {
        lt::session_params sp = _session->session_state(lt::session::save_dht_state);
        std::vector<char> buf = lt::write_session_params_buf(sp, lt::session::save_dht_state);
        return [NSData dataWithBytes:buf.data() length:buf.size()];
    } catch (...) {
        return nil;
    }
}

- (void)shutdown {
    std::unique_ptr<lt::session> session;
    {
        std::lock_guard<std::mutex> lock(_mutex);
        session = std::move(_session);
        _handles.clear();
    }
    // Destroying the session blocks until trackers are notified (bounded by libtorrent timeouts).
    session.reset();
}

- (nullable NSString *)addTorrent:(TDAddParams *)params error:(NSError **)error {
    try {
        lt::add_torrent_params atp;
        lt::error_code ec;
        bool fromResume = false;

        if (params.resumeData.length > 0) {
            lt::error_code rec;
            atp = lt::read_resume_data(spanOf(params.resumeData), rec);
            if (!rec) fromResume = true;
            else atp = lt::add_torrent_params();
        }

        if (!fromResume || !atp.ti) {
            if (params.torrentData.length > 0) {
                auto ti = std::make_shared<lt::torrent_info>(spanOf(params.torrentData), ec, lt::from_span);
                if (ec) {
                    if (error) *error = TDMakeError(TDErrorInvalidInput, ns(ec.message()));
                    return nil;
                }
                atp.ti = ti;
            } else if (!fromResume && params.magnetURI.length > 0) {
                lt::parse_magnet_uri(str(params.magnetURI), atp, ec);
                if (ec) {
                    if (error) *error = TDMakeError(TDErrorInvalidInput, ns(ec.message()));
                    return nil;
                }
            } else if (!fromResume) {
                if (error) *error = TDMakeError(TDErrorInvalidInput, @"No torrent source was provided.");
                return nil;
            }
        }

        atp.save_path = str(params.savePath);
        // We run our own queue and never stop seeding automatically, so torrents are not
        // auto-managed (libtorrent's ratio and seed-time limits only apply to auto-managed torrents).
        atp.flags &= ~lt::torrent_flags::auto_managed;
        atp.flags &= ~lt::torrent_flags::paused;
        atp.flags |= lt::torrent_flags::duplicate_is_error;
        if (params.startPaused) atp.flags |= lt::torrent_flags::paused;
        if (params.metadataOnly) atp.flags |= lt::torrent_flags::default_dont_download;
        if (params.filePriorities.count > 0) atp.file_priorities = toPriorities(params.filePriorities);
        atp.download_limit = params.downloadLimit > 0 ? params.downloadLimit : -1;
        atp.upload_limit = params.uploadLimit > 0 ? params.uploadLimit : -1;

        std::lock_guard<std::mutex> lock(_mutex);
        if (!_session) {
            if (error) *error = TDMakeError(TDErrorUnavailable, @"The torrent engine is not running.");
            return nil;
        }
        lt::torrent_handle h = _session->add_torrent(std::move(atp), ec);
        if (ec) {
            NSInteger code = (ec == lt::errors::duplicate_torrent) ? TDErrorDuplicate : TDErrorEngine;
            if (error) *error = TDMakeError(code, ns(ec.message()));
            return nil;
        }
        if (params.trackers) h.replace_trackers(toTrackers(params.trackers));
        std::string const key = keyFor(h.info_hashes());
        _handles[key] = h;
        return ns(key);
    } catch (std::exception const& ex) {
        if (error) *error = TDMakeError(TDErrorEngine, @(ex.what()));
        return nil;
    }
}

- (void)removeTorrent:(NSString *)infoHash deleteFiles:(BOOL)deleteFiles {
    std::lock_guard<std::mutex> lock(_mutex);
    auto it = _handles.find(str(infoHash));
    if (it == _handles.end() || !_session) return;
    try {
        _session->remove_torrent(it->second, deleteFiles ? lt::session::delete_files : lt::remove_flags_t{});
    } catch (...) {}
    _handles.erase(it);
}

- (void)pauseTorrent:(NSString *)infoHash {
    lt::torrent_handle h = [self handleFor:infoHash];
    try {
        h.unset_flags(lt::torrent_flags::auto_managed);
        h.pause();
        h.save_resume_data(lt::torrent_handle::save_info_dict);
    } catch (...) {}
}

- (void)resumeTorrent:(NSString *)infoHash {
    lt::torrent_handle h = [self handleFor:infoHash];
    try {
        h.unset_flags(lt::torrent_flags::auto_managed);
        h.resume();
    } catch (...) {}
}

- (void)setFilePriorities:(NSArray<NSNumber *> *)priorities forTorrent:(NSString *)infoHash {
    lt::torrent_handle h = [self handleFor:infoHash];
    try {
        h.prioritize_files(toPriorities(priorities));
    } catch (...) {}
}

- (void)setDownloadLimit:(int)downloadLimit uploadLimit:(int)uploadLimit forTorrent:(NSString *)infoHash {
    lt::torrent_handle h = [self handleFor:infoHash];
    try {
        h.set_download_limit(downloadLimit > 0 ? downloadLimit : -1);
        h.set_upload_limit(uploadLimit > 0 ? uploadLimit : -1);
    } catch (...) {}
}

- (NSArray<TDTorrentStatus *> *)allStatuses {
    std::vector<lt::torrent_status> statuses;
    {
        std::lock_guard<std::mutex> lock(_mutex);
        if (!_session) return @[];
        try {
            statuses = _session->get_torrent_status([](lt::torrent_status const&) { return true; },
                                                    lt::torrent_handle::query_name
                                                        | lt::torrent_handle::query_torrent_file
                                                        | lt::torrent_handle::query_accurate_download_counters);
        } catch (...) {
            return @[];
        }
    }

    NSMutableArray<TDTorrentStatus *> *result = [NSMutableArray arrayWithCapacity:statuses.size()];
    for (lt::torrent_status const& st : statuses) {
        TDTorrentStatus *s = [TDTorrentStatus new];
        s.infoHash = ns(keyFor(st.info_hashes));
        s.name = ns(st.name);
        s.state = mapState(st.state);
        s.paused = (st.flags & lt::torrent_flags::paused) ? YES : NO;
        s.hasMetadata = st.has_metadata;
        s.finished = st.is_finished;
        s.seeding = st.is_seeding;
        s.progress = st.progress;
        s.downloadRate = st.download_payload_rate;
        s.uploadRate = st.upload_payload_rate;
        s.totalDownloaded = st.all_time_download;
        s.totalUploaded = st.all_time_upload;
        s.totalWanted = st.total_wanted;
        s.totalWantedDone = st.total_wanted_done;
        if (auto ti = st.torrent_file.lock()) s.totalSize = ti->total_size();
        s.numPeers = st.num_peers;
        s.numSeeds = st.num_seeds;
        s.listPeers = st.list_peers;
        s.listSeeds = st.list_seeds;
        s.swarmComplete = st.num_complete;
        s.swarmIncomplete = st.num_incomplete;
        if (st.errc) s.errorMessage = ns(st.errc.message());
        s.currentTracker = nsOrNil(st.current_tracker);
        [result addObject:s];
    }
    return result;
}

- (NSArray<TDFileEntry *> *)filesForTorrent:(NSString *)infoHash {
    lt::torrent_handle h = [self handleFor:infoHash];
    try {
        std::shared_ptr<lt::torrent_info const> ti = h.torrent_file();
        if (!ti) return @[];
        lt::file_storage const& fs = ti->files();
        std::vector<std::int64_t> progress = h.file_progress(lt::torrent_handle::piece_granularity);
        std::vector<lt::download_priority_t> prios = h.get_file_priorities();
        NSMutableArray<TDFileEntry *> *files = [NSMutableArray array];
        for (lt::file_index_t i : fs.file_range()) {
            std::size_t const idx = static_cast<std::size_t>(static_cast<int>(i));
            std::int64_t const done = idx < progress.size() ? progress[idx] : 0;
            int const prio = idx < prios.size() ? static_cast<int>(static_cast<std::uint8_t>(prios[idx])) : 4;
            [files addObject:makeFile(fs, i, done, prio)];
        }
        return files;
    } catch (...) {
        return @[];
    }
}

- (NSArray<TDTrackerEntry *> *)trackersForTorrent:(NSString *)infoHash {
    lt::torrent_handle h = [self handleFor:infoHash];
    try {
        std::vector<lt::announce_entry> list = h.trackers();
        NSMutableArray<TDTrackerEntry *> *result = [NSMutableArray arrayWithCapacity:list.size()];
        for (lt::announce_entry const& ae : list) {
            TDTrackerEntry *t = [TDTrackerEntry new];
            t.url = ns(ae.url);
            t.tier = ae.tier;
            bool working = false, updating = false, contacted = false, failed = false;
            std::string message;
            int complete = -1, incomplete = -1;
            for (lt::announce_endpoint const& ep : ae.endpoints) {
                for (lt::announce_infohash const& ih : ep.info_hashes) {
                    if (ih.updating) updating = true;
                    // is_working() is only available with deprecated APIs; this is its definition
                    // restricted to trackers that actually answered.
                    if (ih.fails == 0 && ih.start_sent) working = true;
                    if (ih.fails > 0) failed = true;
                    if (ih.start_sent || ih.fails > 0) contacted = true;
                    if (ih.last_error) message = ih.last_error.message();
                    else if (message.empty() && !ih.message.empty()) message = ih.message;
                    complete = std::max(complete, ih.scrape_complete);
                    incomplete = std::max(incomplete, ih.scrape_incomplete);
                }
            }
            t.working = working;
            t.updating = updating;
            t.contacted = contacted || working;
            t.failed = failed && !working;
            t.message = nsOrNil(message);
            t.scrapeComplete = complete;
            t.scrapeIncomplete = incomplete;
            [result addObject:t];
        }
        return result;
    } catch (...) {
        return @[];
    }
}

- (void)replaceTrackers:(NSArray<NSString *> *)urls forTorrent:(NSString *)infoHash {
    lt::torrent_handle h = [self handleFor:infoHash];
    try {
        h.replace_trackers(toTrackers(urls));
        h.force_reannounce();
    } catch (...) {}
}

- (void)forceReannounce:(NSString *)infoHash {
    lt::torrent_handle h = [self handleFor:infoHash];
    try { h.force_reannounce(); } catch (...) {}
}

- (nullable TDTorrentInfo *)infoForTorrent:(NSString *)infoHash {
    lt::torrent_handle h = [self handleFor:infoHash];
    try {
        std::shared_ptr<lt::torrent_info const> ti = h.torrent_file();
        if (!ti) return nil;
        return makeInfo(*ti);
    } catch (...) {
        return nil;
    }
}

- (nullable NSData *)torrentFileForTorrent:(NSString *)infoHash {
    lt::torrent_handle h = [self handleFor:infoHash];
    try {
        std::shared_ptr<lt::torrent_info const> ti = h.torrent_file();
        if (!ti) return nil;
        lt::create_torrent ct(*ti);
        lt::entry e = ct.generate();
        std::vector<char> buf;
        lt::bencode(std::back_inserter(buf), e);
        return [NSData dataWithBytes:buf.data() length:buf.size()];
    } catch (...) {
        return nil;
    }
}

- (void)requestResumeData {
    std::vector<lt::torrent_handle> handles;
    {
        std::lock_guard<std::mutex> lock(_mutex);
        for (auto const& kv : _handles) handles.push_back(kv.second);
    }
    for (lt::torrent_handle& h : handles) {
        try {
            if (h.is_valid()) h.save_resume_data(lt::torrent_handle::save_info_dict);
        } catch (...) {}
    }
}

- (NSArray<TDEvent *> *)popEvents {
    std::lock_guard<std::mutex> alertLock(_alertMutex);
    std::vector<lt::alert*> alerts;
    {
        std::lock_guard<std::mutex> lock(_mutex);
        if (!_session) return @[];
        _session->pop_alerts(&alerts);
    }

    NSMutableArray<TDEvent *> *events = [NSMutableArray array];
    for (lt::alert* a : alerts) {
        try {
            if (auto* x = lt::alert_cast<lt::add_torrent_alert>(a)) {
                if (!x->error && x->handle.is_valid()) [events addObject:makeEvent(TDEventKindAdded, keyFor(x->handle.info_hashes()))];
            } else if (auto* x = lt::alert_cast<lt::metadata_received_alert>(a)) {
                [events addObject:makeEvent(TDEventKindMetadataReceived, keyFor(x->handle.info_hashes()))];
            } else if (auto* x = lt::alert_cast<lt::torrent_finished_alert>(a)) {
                [events addObject:makeEvent(TDEventKindFinished, keyFor(x->handle.info_hashes()))];
            } else if (auto* x = lt::alert_cast<lt::torrent_paused_alert>(a)) {
                [events addObject:makeEvent(TDEventKindPaused, keyFor(x->handle.info_hashes()))];
            } else if (auto* x = lt::alert_cast<lt::torrent_resumed_alert>(a)) {
                [events addObject:makeEvent(TDEventKindResumed, keyFor(x->handle.info_hashes()))];
            } else if (auto* x = lt::alert_cast<lt::torrent_removed_alert>(a)) {
                [events addObject:makeEvent(TDEventKindRemoved, keyFor(x->info_hashes))];
            } else if (auto* x = lt::alert_cast<lt::torrent_error_alert>(a)) {
                TDEvent *e = makeEvent(TDEventKindTorrentError, keyFor(x->handle.info_hashes()));
                e.message = ns(x->error.message());
                [events addObject:e];
            } else if (auto* x = lt::alert_cast<lt::file_error_alert>(a)) {
                TDEvent *e = makeEvent(TDEventKindFileError, keyFor(x->handle.info_hashes()));
                e.message = ns(x->error.message());
                [events addObject:e];
            } else if (auto* x = lt::alert_cast<lt::tracker_error_alert>(a)) {
                TDEvent *e = makeEvent(TDEventKindTrackerError, keyFor(x->handle.info_hashes()));
                std::string reason = x->failure_reason();
                e.message = ns(reason.empty() ? x->error.message() : reason);
                e.url = ns(x->tracker_url());
                [events addObject:e];
            } else if (auto* x = lt::alert_cast<lt::save_resume_data_alert>(a)) {
                std::vector<char> buf = lt::write_resume_data_buf(x->params);
                TDEvent *e = makeEvent(TDEventKindResumeData, keyFor(x->params.info_hashes));
                e.data = [NSData dataWithBytes:buf.data() length:buf.size()];
                [events addObject:e];
            } else if (auto* x = lt::alert_cast<lt::listen_failed_alert>(a)) {
                TDEvent *e = makeEvent(TDEventKindListenFailed, std::string());
                e.message = ns(x->message());
                [events addObject:e];
            }
        } catch (...) {
            // A handle became invalid between the alert and this call; skip it.
        }
    }
    return events;
}

@end

#else // libtorrent not linked: a clearly non-functional stub.

@implementation TDSession

+ (BOOL)isAvailable {
    return NO;
}

+ (NSString *)libraryVersion {
    return @"unavailable";
}

+ (nullable TDTorrentInfo *)inspectTorrentData:(NSData *)data error:(NSError **)error {
    if (error) *error = TDMakeError(TDErrorUnavailable, @"This build does not include libtorrent.");
    return nil;
}

- (nullable instancetype)initWithSettings:(TDSessionSettings *)settings
                                stateData:(nullable NSData *)stateData
                                    error:(NSError **)error {
    self = [super init];
    if (error) *error = TDMakeError(TDErrorUnavailable, @"This build does not include libtorrent. Run scripts/build-libtorrent.sh and rebuild.");
    return nil;
}

- (void)applySettings:(TDSessionSettings *)settings {}
- (void)setSessionPaused:(BOOL)paused {}
- (nullable NSData *)sessionStateData { return nil; }
- (void)shutdown {}
- (nullable NSString *)addTorrent:(TDAddParams *)params error:(NSError **)error {
    if (error) *error = TDMakeError(TDErrorUnavailable, @"This build does not include libtorrent.");
    return nil;
}
- (void)removeTorrent:(NSString *)infoHash deleteFiles:(BOOL)deleteFiles {}
- (void)pauseTorrent:(NSString *)infoHash {}
- (void)resumeTorrent:(NSString *)infoHash {}
- (void)setFilePriorities:(NSArray<NSNumber *> *)priorities forTorrent:(NSString *)infoHash {}
- (void)setDownloadLimit:(int)downloadLimit uploadLimit:(int)uploadLimit forTorrent:(NSString *)infoHash {}
- (NSArray<TDTorrentStatus *> *)allStatuses { return @[]; }
- (NSArray<TDFileEntry *> *)filesForTorrent:(NSString *)infoHash { return @[]; }
- (NSArray<TDTrackerEntry *> *)trackersForTorrent:(NSString *)infoHash { return @[]; }
- (void)replaceTrackers:(NSArray<NSString *> *)urls forTorrent:(NSString *)infoHash {}
- (void)forceReannounce:(NSString *)infoHash {}
- (nullable TDTorrentInfo *)infoForTorrent:(NSString *)infoHash { return nil; }
- (nullable NSData *)torrentFileForTorrent:(NSString *)infoHash { return nil; }
- (void)requestResumeData {}
- (NSArray<TDEvent *> *)popEvents { return @[]; }

@end

#endif

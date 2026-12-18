/// Experimental DLHD Live TV integration.
/// Removable: delete `lib/providers/dlhd/` and the two merge/play hooks.
library;

/// Feature switch — set false to hide DLHD without deleting code.
const bool kDlhdEnabled = true;

/// Prefer dembed (unwrap) path first — wideiptv/bluetier is often unreachable
/// and waiting on connection refused made startup very slow.
const bool kDlhdPreferPlayerEndpoint = false;

/// Skip playlist preflight on the dembed path (extra RTT). Media3 + unwrap
/// will fail clearly if the playlist is bad.
const bool kDlhdSkipDembedPreflight = true;

/// Brief in-memory resolve cache so flipping channels back is faster.
/// Not persisted; expired tokens are not reused past [kDlhdResolveCacheTtl].
const Duration kDlhdResolveCacheTtl = Duration(seconds: 45);

const String kDlhdCategory = 'DLHD';
const String kDlhdIdPrefix = 'dlhd_';
const String kDlhdBaseHost = 'https://dlive.sx';
const String kDlhdDembedHost = 'https://dembed.top';
const String kDlhdChannelsIndexUrl = 'https://dlive.sx/24-7-channels.php';

/// Curated DLHD channels shown in Live TV (merged unless already in Firestore).
/// Empty by default so no hardcoded dummy channels are injected into user's list.
const List<Map<String, String>> kDlhdTestChannels = [];

/// When false, [DlhdApi] may scrape [kDlhdChannelsIndexUrl] (not used in v1).
const bool kDlhdUseTestChannelsOnly = true;

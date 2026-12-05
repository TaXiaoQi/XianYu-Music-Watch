
use xianyu_core::music::lyrics::build_structured_lyrics_payload;
use xianyu_core::music::url_resolver::LxUrlSongInfo;
use flutter_rust_bridge::frb;

// =========================================================================
// 歌词解析（第三批）
// =========================================================================

pub fn parse_lyrics(raw_lyrics: String) -> String {
    serde_json::to_string(&build_structured_lyrics_payload(raw_lyrics))
        .unwrap_or_else(|_| "{}".to_string())
}

// =========================================================================
// 音乐源 URL 直链解析（第二批）
// =========================================================================

pub async fn lx_search(source: String, keyword: String, limit: u32) -> Result<String, String> {
    let items = xianyu_core::music::lx_search::lx_search(&source, &keyword, limit).await?;
    serde_json::to_string(&items).map_err(|e| e.to_string())
}

pub async fn tx_search_albums(keyword: String, page: u32, limit: u32) -> Result<String, String> {
    let items = xianyu_core::music::lx_search::tx_search_albums(&keyword, page, limit).await?;
    serde_json::to_string(&items).map_err(|e| e.to_string())
}

pub async fn tx_album_songs(album_mid: String, page: u32, limit: u32) -> Result<String, String> {
    let items = xianyu_core::music::lx_search::tx_album_songs(&album_mid, page, limit).await?;
    serde_json::to_string(&items).map_err(|e| e.to_string())
}

pub async fn tx_batch_track_interval(song_ids_json: String) -> Result<String, String> {
    let song_ids: Vec<String> = serde_json::from_str(&song_ids_json).map_err(|e| e.to_string())?;
    let map = xianyu_core::music::lx_search::tx_batch_track_interval(&song_ids).await?;
    serde_json::to_string(&map).map_err(|e| e.to_string())
}

pub async fn lx_search_playlists(
    source: String,
    keyword: String,
    page: u32,
    limit: u32,
) -> Result<String, String> {
    let items =
        xianyu_core::music::lx_catalog::lx_search_playlists(&source, &keyword, page, limit).await?;
    serde_json::to_string(&items).map_err(|e| e.to_string())
}

pub async fn lx_playlist_tracks(
    source: String,
    playlist_id: String,
    page: u32,
    limit: u32,
) -> Result<String, String> {
    let result =
        xianyu_core::music::lx_catalog::lx_playlist_tracks(&source, &playlist_id, page, limit).await?;
    serde_json::to_string(&result).map_err(|e| e.to_string())
}

pub async fn lx_album_songs(
    source: String,
    album_id: String,
    page: u32,
    limit: u32,
) -> Result<String, String> {
    let items = xianyu_core::music::lx_catalog::lx_album_songs(&source, &album_id, page, limit).await?;
    serde_json::to_string(&items).map_err(|e| e.to_string())
}

/// LX 榜单分组（兜底模块 lx_toplist 的 builtin 后端）。
/// `sources` 为 wy/kg/kw/tx 子集；返回单分组
/// `[{ "title": "音源榜单", "data": [board] }]` 的 JSON（board 含
/// id/title/coverImg/description/source），失败平台跳过。
pub async fn lx_toplist_boards(sources: Vec<String>) -> Result<String, String> {
    let boards = xianyu_core::music::lx_toplist::lx_toplist_boards(&sources).await;
    serde_json::to_string(&boards).map_err(|e| e.to_string())
}

/// LX 榜单歌曲页。返回 `{ "list": [LxSearchItem], "isEnd": bool }` 的 JSON
/// （isEnd=list.len()<limit）。
pub async fn lx_toplist_board_songs(
    source: String,
    board_id: String,
    page: u32,
    limit: u32,
) -> Result<String, String> {
    // 与内部 clamp 规则一致：0 视为默认 30，上限 100，isEnd 按实际 limit 计算
    let limit = if limit == 0 { 30 } else { limit.clamp(1, 100) };
    let list =
        xianyu_core::music::lx_toplist::lx_toplist_board_songs(&source, &board_id, page, limit).await?;
    let is_end = (list.len() as u32) < limit;
    serde_json::to_string(&LxToplistDetailResult { list, is_end }).map_err(|e| e.to_string())
}

#[derive(serde::Serialize)]
#[serde(rename_all = "camelCase")]
struct LxToplistDetailResult {
    list: Vec<xianyu_core::music::lx_search::LxSearchItem>,
    is_end: bool,
}

// =========================================================================
// 歌词在线抓取（第三批）
// =========================================================================

pub async fn fetch_lyric_from_source(
    source: String,
    song_info_json: String,
) -> Result<String, String> {
    let song_info: xianyu_core::music::lyric_fetcher::LyricSongInfo =
        serde_json::from_str(&song_info_json).map_err(|e| e.to_string())?;
    let result = xianyu_core::music::lyric_fetcher::fetch_lyric_from_source(source, song_info).await?;
    match result {
        Some(r) => serde_json::to_string(&r).map_err(|e| e.to_string()),
        None => Ok("null".to_string()),
    }
}

/// 解密插件返回的加密歌词密文（QQ QRC / 酷我 e-lrc，3DES+zlib 压缩包 hex）。
/// 与移动端/桌面端同一后端实现——前端在密文检测命中后直接调本函数解密复用。
pub fn decrypt_plugin_lyric(encrypted_hex: String) -> Result<String, String> {
    xianyu_core::music::lyric_fetcher::qrc_decrypt(&encrypted_hex)
}

// =========================================================================
// 歌单导入（下沉自移动端 playlist_fetcher，对齐前端 playlistImport*.ts）
// =========================================================================

/// 从指定音源抓取歌单详情（wy/tx/kw/kg/qishui）。
///
/// - `raw_id`：歌单 ID / 链接 / 短码原文
///
/// 返回 `PlaylistImportResult{source,songs,total,info}`（camelCase）的 JSON；
/// serde 字段名与桌面端契约冻结一致。
pub async fn fetch_playlist_from_source(source: String, raw_id: String) -> Result<String, String> {
    let result =
        xianyu_core::music::playlist_fetcher::fetch_playlist_from_source(source, raw_id).await?;
    serde_json::to_string(&result).map_err(|e| e.to_string())
}

// =========================================================================
// WebDAV 云盘（第四批）
// =========================================================================

fn parse_remote_source(
    json: &str,
) -> Result<xianyu_core::remote::types::RemoteSourceCredentials, String> {
    serde_json::from_str(json).map_err(|e| format!("WebDAV 源 JSON 无效: {e}"))
}

pub async fn webdav_test_connection(source_json: String) -> Result<(), String> {
    let source = parse_remote_source(&source_json)?;
    xianyu_core::remote::webdav::test_connection(&source).await
}

pub async fn webdav_browse_directory(
    source_json: String,
    path: String,
) -> Result<String, String> {
    let source = parse_remote_source(&source_json)?;
    let entries = xianyu_core::remote::webdav::list_directory(
        xianyu_core::remote::webdav::shared_client(),
        &source,
        &path,
    )
    .await?;
    serde_json::to_string(&entries).map_err(|e| e.to_string())
}

#[derive(Default, serde::Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct WebdavSourceOverrides {
    pub base_url: Option<String>,
    pub username: Option<String>,
    pub root_path: Option<String>,
}

pub async fn webdav_test_saved_source(
    db_path: String,
    source_id: String,
    overrides_json: String,
) -> Result<(), String> {
    let conn = open_scan_conn(&db_path)?;
    let mut source = xianyu_core::remote::repository::get_source(&conn, &source_id)?;
    let overrides: WebdavSourceOverrides = if overrides_json.trim().is_empty() {
        WebdavSourceOverrides::default()
    } else {
        serde_json::from_str(&overrides_json).map_err(|e| e.to_string())?
    };
    if let Some(base_url) = overrides.base_url {
        let trimmed = base_url.trim().trim_end_matches('/').to_string();
        if !trimmed.is_empty() {
            source.base_url = trimmed;
        }
    }
    if overrides.username.is_some() {
        source.username = overrides.username.filter(|v| !v.trim().is_empty());
    }
    if let Some(root_path) = overrides.root_path {
        let trimmed = root_path.trim().to_string();
        if !trimmed.is_empty() {
            source.root_path = trimmed;
        }
    }
    xianyu_core::remote::webdav::test_connection(&source).await
}

// =========================================================================
// 响度归一化（第四批）
// =========================================================================

pub fn loudness_playback_gain_for_file(
    file_path: String,
    gain_offset_db: f32,
    prevent_clipping: bool,
) -> f32 {
    let path = std::path::Path::new(&file_path);
    let Some((tag_gain, tag_peak)) = xianyu_core::player::loudness::extract_replaygain_from_path(path)
    else {
        return 1.0;
    };
    let record = xianyu_core::player::loudness::LoudnessRecord {
        song_id: 0,
        song_path: file_path,
        loudness_lufs: None,
        estimated_loudness_lufs: None,
        sample_peak: None,
        true_peak: None,
        tag_track_gain_db: Some(tag_gain as f64),
        tag_track_peak: tag_peak.map(|p| p as f64),
        tag_album_gain_db: None,
        tag_album_peak: None,
        tag_r128_track_gain_db: None,
        tag_r128_album_gain_db: None,
        file_size: 0,
        file_modified_at: 0,
        scan_source: "tag_replaygain".to_string(),
        analyzer_name: None,
        analyzer_version: 1,
        scan_status: "scanned".to_string(),
        scanned_at: None,
        error_message: None,
    };
    xianyu_core::player::loudness::calculate_playback_gain(&record, gain_offset_db, prevent_clipping)
}

pub fn get_track_loudness_info(db_path: String, song_id: i64) -> Result<String, String> {
    let conn = open_stats_conn(&db_path)?;
    let record = xianyu_core::player::loudness::get_song_loudness_record(&conn, song_id)?;
    match record {
        Some(r) => serde_json::to_string(&r).map_err(|e| e.to_string()),
        None => Ok("null".to_string()),
    }
}

// =========================================================================
// 听歌统计（第五批）
// =========================================================================

fn stats_schema_ready() -> &'static std::sync::Mutex<std::collections::HashSet<String>> {
    static READY: std::sync::OnceLock<std::sync::Mutex<std::collections::HashSet<String>>> =
        std::sync::OnceLock::new();
    READY.get_or_init(|| std::sync::Mutex::new(std::collections::HashSet::new()))
}

fn open_stats_conn(db_path: &str) -> Result<rusqlite::Connection, String> {
    let conn = rusqlite::Connection::open(db_path).map_err(|e| e.to_string())?;
    xianyu_core::database::schema::configure_connection(&conn)?;
    let mut ready = stats_schema_ready()
        .lock()
        .unwrap_or_else(|e| e.into_inner());
    if !ready.contains(db_path) {
        xianyu_core::database::schema::ensure_base_schema(&conn)?;
        xianyu_core::database::migrations::run_migrations(&conn)?;
        ready.insert(db_path.to_string());
    }
    Ok(conn)
}

pub fn stats_record_play(db_path: String, payload_json: String) -> Result<(), String> {
    let payload: xianyu_core::statistics::RecordPlayPayload =
        serde_json::from_str(&payload_json).map_err(|e| e.to_string())?;
    let mut conn = open_stats_conn(&db_path)?;
    xianyu_core::statistics::record_play(&mut conn, payload)
}

pub fn stats_get_listen_durations(db_path: String) -> Result<String, String> {
    let conn = open_stats_conn(&db_path)?;
    let v = xianyu_core::statistics::get_listen_durations(&conn)?;
    serde_json::to_string(&v).map_err(|e| e.to_string())
}

pub fn stats_get_behavior_stats(
    db_path: String,
    time_range_json: String,
) -> Result<String, String> {
    let tr: xianyu_core::statistics::TimeRange =
        serde_json::from_str(&time_range_json).map_err(|e| e.to_string())?;
    let conn = open_stats_conn(&db_path)?;
    let v = xianyu_core::statistics::get_behavior_stats(&conn, tr)?;
    serde_json::to_string(&v).map_err(|e| e.to_string())
}

pub fn stats_get_recent_history(db_path: String, limit: Option<usize>) -> Result<String, String> {
    let conn = open_stats_conn(&db_path)?;
    let v = xianyu_core::statistics::get_recent_history(&conn, limit)?;
    serde_json::to_string(&v).map_err(|e| e.to_string())
}

pub fn stats_add_to_history(db_path: String, song_path: String) -> Result<(), String> {
    let conn = open_stats_conn(&db_path)?;
    xianyu_core::statistics::add_to_history(&conn, song_path)
}

pub fn stats_clear_recent_history(db_path: String) -> Result<(), String> {
    let conn = open_stats_conn(&db_path)?;
    xianyu_core::statistics::clear_recent_history(&conn)
}

pub fn stats_remove_from_recent_history(
    db_path: String,
    song_paths: Vec<String>,
) -> Result<(), String> {
    let mut conn = open_stats_conn(&db_path)?;
    xianyu_core::statistics::remove_from_recent_history(&mut conn, song_paths)
}

pub fn stats_export_statistics_file(
    db_path: String,
    options_json: String,
) -> Result<String, String> {
    let options: xianyu_core::statistics::StatisticsExportOptions =
        serde_json::from_str(&options_json).map_err(|e| e.to_string())?;
    let conn = open_stats_conn(&db_path)?;
    let v = xianyu_core::statistics::export_statistics_file(&conn, options)?;
    serde_json::to_string(&v).map_err(|e| e.to_string())
}

pub fn stats_preview_statistics_import(
    db_path: String,
    options_json: String,
) -> Result<String, String> {
    let options: xianyu_core::statistics::StatisticsImportPreviewOptions =
        serde_json::from_str(&options_json).map_err(|e| e.to_string())?;
    let conn = open_stats_conn(&db_path)?;
    let v = xianyu_core::statistics::preview_statistics_import(&conn, options)?;
    serde_json::to_string(&v).map_err(|e| e.to_string())
}

pub fn stats_import_statistics_file(
    db_path: String,
    options_json: String,
) -> Result<String, String> {
    let options: xianyu_core::statistics::StatisticsImportOptions =
        serde_json::from_str(&options_json).map_err(|e| e.to_string())?;
    let mut conn = open_stats_conn(&db_path)?;
    let v = xianyu_core::statistics::import_statistics_file(&mut conn, options)?;
    serde_json::to_string(&v).map_err(|e| e.to_string())
}

pub(crate) fn open_scan_conn(db_path: &str) -> Result<rusqlite::Connection, String> {
    let conn = rusqlite::Connection::open(db_path).map_err(|e| e.to_string())?;
    xianyu_core::database::schema::configure_connection(&conn)?;
    xianyu_core::database::schema::ensure_base_schema(&conn)?;
    xianyu_core::database::migrations::run_migrations(&conn)?;
    Ok(conn)
}

// =========================================================================
// 音乐库扫描（第六批）
// =========================================================================

pub fn scan_music_folder(
    db_path: String,
    folder_path: String,
    minimum_duration_seconds: Option<u32>,
    minimum_file_size_bytes: Option<i64>,
    allowed_formats: Option<Vec<String>>,
) -> Result<String, String> {
    let conn = open_scan_conn(&db_path)?;
    let db_conn = std::sync::Arc::new(std::sync::Mutex::new(conn));
    let options = xianyu_core::music::scanner::ScanOptions::new(
        minimum_duration_seconds,
        allowed_formats,
    )
    .with_minimum_file_size_bytes(minimum_file_size_bytes.map(|v| v.max(0) as u64));
    let cover_cache_dir = xianyu_core::music::scanner::derive_cover_cache_dir(&db_path);
    let songs = xianyu_core::music::scanner::scan_single_directory_internal(
        folder_path,
        db_conn,
        None,
        None,
        1,
        1,
        options,
        cover_cache_dir,
    )?;
    serde_json::to_string(&songs).map_err(|e| e.to_string())
}

pub fn parse_audio_files(
    paths: Vec<String>,
    minimum_duration_seconds: Option<u32>,
    minimum_file_size_bytes: Option<i64>,
) -> Result<String, String> {
    let songs = xianyu_core::music::scanner::parse_audio_files(
        paths,
        minimum_duration_seconds,
        minimum_file_size_bytes.map(|v| v.max(0) as u64),
    )?;
    serde_json::to_string(&songs).map_err(|e| e.to_string())
}

pub fn parse_music_folder(
    folder_path: String,
    minimum_duration_seconds: Option<u32>,
    minimum_file_size_bytes: Option<i64>,
) -> Result<String, String> {
    let songs = xianyu_core::music::scanner::parse_music_folder(
        folder_path,
        minimum_duration_seconds,
        minimum_file_size_bytes.map(|v| v.max(0) as u64),
    )?;
    serde_json::to_string(&songs).map_err(|e| e.to_string())
}

pub fn parse_audio_from_fd_android(
    fd: i32,
    file_name: String,
    path_key: String,
    format: String,
) -> Result<String, String> {
    let song = xianyu_core::music::scanner::parse_song_from_fd(fd, &file_name, &path_key, &format)
        .ok_or_else(|| format!("无法解析音频（fd={fd}）"))?;
    serde_json::to_string(&song).map_err(|e| e.to_string())
}

pub fn parse_audio_from_path_android(
    file_path: String,
    file_name: String,
    path_key: String,
    format: String,
) -> Result<String, String> {
    let path = std::path::Path::new(&file_path);
    let song =
        xianyu_core::music::scanner::parse_song_from_file_with_name(path, &file_name, &path_key, &format)
            .ok_or_else(|| format!("无法解析音频（file={file_path}）"))?;
    serde_json::to_string(&song).map_err(|e| e.to_string())
}

pub fn extract_song_cover_thumbnail_from_path(
    cache_root: String,
    source_key: String,
    real_path: String,
) -> Result<String, String> {
    let cache_dir = xianyu_core::music::covers::get_cover_cache_dir(std::path::Path::new(&cache_root));
    xianyu_core::music::covers::get_or_create_thumbnail_from_path(
        &source_key,
        std::path::Path::new(&real_path),
        &cache_dir,
    )
    .ok_or_else(|| "无内嵌封面".to_string())
}

pub fn scan_saf_songs_commit(
    db_path: String,
    folder_key: String,
    songs_json: String,
    minimum_duration_seconds: Option<u32>,
    minimum_file_size_bytes: Option<i64>,
) -> Result<String, String> {
    let songs: Vec<xianyu_core::music::types::Song> =
        serde_json::from_str(&songs_json).map_err(|e| e.to_string())?;
    let mut conn = open_scan_conn(&db_path)?;
    let options = xianyu_core::music::scanner::ScanOptions::new(minimum_duration_seconds, None)
        .with_minimum_file_size_bytes(minimum_file_size_bytes.map(|v| v.max(0) as u64));
    // Watch 桌面端不走 Android SAF 枚举清单，None = 不做删除对账（沿用旧口径）
    xianyu_core::music::scanner::commit_saf_scan_songs(
        &mut conn,
        &folder_key,
        songs,
        &options,
        None,
    )?;
    Ok("ok".to_string())
}

// =========================================================================
// WebDAV 远程源管理（第七批）
// =========================================================================

pub fn list_remote_sources(db_path: String) -> Result<String, String> {
    let conn = open_scan_conn(&db_path)?;
    let sources = xianyu_core::remote::repository::list_sources(&conn)?;
    serde_json::to_string(&sources).map_err(|e| e.to_string())
}

pub fn save_remote_source(db_path: String, source_json: String) -> Result<String, String> {
    let input: xianyu_core::remote::types::RemoteSourceInput =
        serde_json::from_str(&source_json).map_err(|e| e.to_string())?;
    let conn = open_scan_conn(&db_path)?;
    let source = xianyu_core::remote::repository::save_source(&conn, input)?;
    serde_json::to_string(&source).map_err(|e| e.to_string())
}

pub fn remove_remote_source(db_path: String, source_id: String) -> Result<(), String> {
    let mut conn = open_scan_conn(&db_path)?;
    xianyu_core::remote::repository::remove_source(&mut conn, &source_id)
}

pub async fn sync_remote_source(
    db_path: String,
    cache_root: String,
    source_id: String,
) -> Result<String, String> {
    let conn = open_scan_conn(&db_path)?;
    let source = xianyu_core::remote::repository::get_source(&conn, &source_id)?;
    let db_conn = std::sync::Arc::new(std::sync::Mutex::new(conn));
    let result = xianyu_core::remote::scanner::sync_source(
        std::path::Path::new(&cache_root),
        &db_path,
        db_conn,
        source,
    )
    .await?;
    serde_json::to_string(&result).map_err(|e| e.to_string())
}

pub fn get_remote_cache_usage(cache_root: String) -> Result<String, String> {
    let usage = xianyu_core::remote::cache::cache_usage(std::path::Path::new(&cache_root))?;
    serde_json::to_string(&usage).map_err(|e| e.to_string())
}

pub fn clear_remote_cache(cache_root: String) -> Result<String, String> {
    let usage = xianyu_core::remote::cache::clear_cache(std::path::Path::new(&cache_root))?;
    serde_json::to_string(&usage).map_err(|e| e.to_string())
}

pub fn remote_playback_source(db_path: String, remote_uri: String) -> Result<String, String> {
    let conn = open_scan_conn(&db_path)?;
    let source = xianyu_core::remote::cache::remote_playback_source(&conn, &remote_uri)?;
    serde_json::to_string(&source).map_err(|e| e.to_string())
}

// =========================================================================
// 账号认证（第八批）
// =========================================================================

pub async fn auth_authed_request(
    data_dir: String,
    action: String,
    body_json: String,
    fetch_timeout_ms: Option<u64>,
) -> Result<String, String> {
    let body: serde_json::Value = serde_json::from_str(&body_json).map_err(|e| e.to_string())?;
    let payload = xianyu_core::music::auth::authed_request(
        std::path::Path::new(&data_dir),
        action,
        body,
        fetch_timeout_ms,
    )
    .await?;
    serde_json::to_string(&payload).map_err(|e| e.to_string())
}

pub fn auth_save_credentials(
    data_dir: String,
    token: String,
    user_json: String,
) -> Result<(), String> {
    let user: serde_json::Value = serde_json::from_str(&user_json).map_err(|e| e.to_string())?;
    xianyu_core::music::auth::save_auth_credentials(std::path::Path::new(&data_dir), token, user)
}

pub fn auth_get_credentials(data_dir: String) -> Result<String, String> {
    let credentials = xianyu_core::music::auth::get_auth_credentials(std::path::Path::new(&data_dir))?;
    serde_json::to_string(&credentials).map_err(|e| e.to_string())
}

pub fn auth_clear_credentials(data_dir: String) -> Result<(), String> {
    xianyu_core::music::auth::clear_auth_credentials(std::path::Path::new(&data_dir))
}

pub fn auth_set_base_url(data_dir: String, base_url: String) -> Result<(), String> {
    xianyu_core::music::auth::set_auth_base_url(std::path::Path::new(&data_dir), base_url)
}

pub fn auth_set_api_secret(data_dir: String, api_secret: String) -> Result<(), String> {
    xianyu_core::music::auth::set_auth_api_secret(std::path::Path::new(&data_dir), api_secret)
}

// =========================================================================
// 音乐库管理（第九批）
// =========================================================================

pub fn get_library_folders(db_path: String) -> Result<String, String> {
    let conn = open_scan_conn(&db_path)?;
    let folders = xianyu_core::music::library::get_library_folders(&conn)?;
    serde_json::to_string(&folders).map_err(|e| e.to_string())
}

pub fn add_library_folder(db_path: String, path: String) -> Result<(), String> {
    let conn = open_scan_conn(&db_path)?;
    xianyu_core::music::library::add_library_folder(&conn, path)
}

pub fn remove_library_folder(db_path: String, path: String) -> Result<(), String> {
    let mut conn = open_scan_conn(&db_path)?;
    xianyu_core::music::library::remove_library_folder(&mut conn, path)
}

pub fn get_library_songs_cached(db_path: String) -> Result<String, String> {
    let conn = open_scan_conn(&db_path)?;
    let songs = xianyu_core::music::library::get_library_songs_cached(&conn)?;
    serde_json::to_string(&songs).map_err(|e| e.to_string())
}

pub fn get_library_songs_by_paths(db_path: String, paths: Vec<String>) -> Result<String, String> {
    let conn = open_scan_conn(&db_path)?;
    let songs = xianyu_core::music::library::get_library_songs_by_paths(&conn, paths)?;
    serde_json::to_string(&songs).map_err(|e| e.to_string())
}

pub fn search_library_songs(
    db_path: String,
    query: String,
    limit: Option<usize>,
) -> Result<String, String> {
    let conn = open_scan_conn(&db_path)?;
    let songs = xianyu_core::music::library::search_library_songs(&conn, query, limit)?;
    serde_json::to_string(&songs).map_err(|e| e.to_string())
}

pub fn get_library_artist_catalog(db_path: String) -> Result<String, String> {
    let conn = open_scan_conn(&db_path)?;
    let items = xianyu_core::music::library::get_library_artist_catalog(&conn)?;
    serde_json::to_string(&items).map_err(|e| e.to_string())
}

pub fn get_library_album_catalog(db_path: String) -> Result<String, String> {
    let conn = open_scan_conn(&db_path)?;
    let items = xianyu_core::music::library::get_library_album_catalog(&conn)?;
    serde_json::to_string(&items).map_err(|e| e.to_string())
}

pub fn get_library_song_paths_by_artist(
    db_path: String,
    artist_name: String,
) -> Result<String, String> {
    let conn = open_scan_conn(&db_path)?;
    let paths = xianyu_core::music::library::get_library_song_paths_by_artist(&conn, artist_name)?;
    serde_json::to_string(&paths).map_err(|e| e.to_string())
}

pub fn get_library_song_paths_by_album(
    db_path: String,
    album_key: String,
) -> Result<String, String> {
    let conn = open_scan_conn(&db_path)?;
    let paths = xianyu_core::music::library::get_library_song_paths_by_album(&conn, album_key)?;
    serde_json::to_string(&paths).map_err(|e| e.to_string())
}

pub fn get_library_song_paths_for_folder_view(
    db_path: String,
    folder_path: String,
    query: Option<String>,
    sort_mode: String,
) -> Result<String, String> {
    let conn = open_scan_conn(&db_path)?;
    let mode = xianyu_core::music::library::parse_folder_song_sort_mode(&sort_mode)?;
    let paths = xianyu_core::music::library::get_library_song_paths_for_folder_view(
        &conn,
        folder_path,
        query,
        mode,
    )?;
    serde_json::to_string(&paths).map_err(|e| e.to_string())
}

pub fn get_library_hierarchy(db_path: String) -> Result<String, String> {
    let conn = open_scan_conn(&db_path)?;
    let tree = xianyu_core::music::library::get_library_hierarchy(&conn)?;
    serde_json::to_string(&tree).map_err(|e| e.to_string())
}

// =========================================================================
// 封面缓存管理（第十批）
// =========================================================================

pub async fn get_song_cover_thumbnail(
    db_path: String,
    cache_root: String,
    path: String,
) -> Result<String, String> {
    let conn = open_scan_conn(&db_path)?;
    let db_conn = std::sync::Arc::new(std::sync::Mutex::new(conn));
    xianyu_core::music::covers::get_song_cover_thumbnail(
        std::path::PathBuf::from(&cache_root),
        db_conn,
        path,
    )
    .await
}

pub async fn get_song_cover(
    db_path: String,
    cache_root: String,
    path: String,
) -> Result<String, String> {
    let conn = open_scan_conn(&db_path)?;
    let db_conn = std::sync::Arc::new(std::sync::Mutex::new(conn));
    xianyu_core::music::covers::get_song_cover(std::path::PathBuf::from(&cache_root), db_conn, path).await
}

pub fn extract_song_cover_thumbnail_from_fd(
    cache_root: String,
    path: String,
    fd: i32,
) -> Result<String, String> {
    let cache_dir = xianyu_core::music::covers::get_cover_cache_dir(std::path::Path::new(&cache_root));
    std::thread::spawn(move || {
        xianyu_core::music::covers::get_or_create_thumbnail_from_fd(&path, fd, &cache_dir)
    })
    .join()
    .map_err(|_| "缩略图生成线程异常".to_string())?
    .ok_or_else(|| "无内嵌封面".to_string())
}

// =========================================================================
// 文件操作（第十一批）
// =========================================================================

pub async fn get_song_lyrics_payload(db_path: String, path: String) -> Result<String, String> {
    let conn = open_scan_conn(&db_path)?;
    let db_conn = std::sync::Arc::new(std::sync::Mutex::new(conn));
    xianyu_core::music::lyrics::get_song_lyrics_payload(path, db_conn).await
}

pub async fn get_song_lyrics_for_edit(path: String) -> Result<String, String> {
    xianyu_core::music::lyrics::get_song_lyrics_for_edit(path).await
}

pub async fn save_song_lyrics(
    path: String,
    lyrics: String,
    source: String,
    source_path: Option<String>,
) -> Result<String, String> {
    let source = match source.as_str() {
        "embedded" => xianyu_core::music::types::LyricsStorageSource::Embedded,
        "sidecar" => xianyu_core::music::types::LyricsStorageSource::Sidecar,
        "empty" => xianyu_core::music::types::LyricsStorageSource::Empty,
        other => return Err(format!("未知歌词存储来源: {other}")),
    };
    xianyu_core::music::lyrics::save_song_lyrics(path, lyrics, source, source_path).await
}

pub async fn get_song_lyrics(db_path: String, path: String) -> Result<String, String> {
    let conn = open_scan_conn(&db_path)?;
    let db_conn = std::sync::Arc::new(std::sync::Mutex::new(conn));
    xianyu_core::music::lyrics::get_song_lyrics(path, db_conn).await
}

pub fn read_lyrics_file(path: String) -> Result<String, String> {
    xianyu_core::music::lyrics::read_lyrics_file(path)
}

pub fn save_song_background(
    db_path: String,
    song_backgrounds_root: String,
    song_path: String,
    background_path: String,
) -> Result<String, String> {
    let conn = open_scan_conn(&db_path)?;
    xianyu_core::music::files::save_song_background(
        &conn,
        std::path::Path::new(&song_backgrounds_root),
        song_path,
        background_path,
    )
}

pub fn get_song_background(db_path: String, song_path: String) -> Result<String, String> {
    let conn = open_scan_conn(&db_path)?;
    let result = xianyu_core::music::files::get_song_background(&conn, song_path)?;
    serde_json::to_string(&result).map_err(|e| e.to_string())
}

pub fn clear_song_background(
    db_path: String,
    song_backgrounds_root: String,
    song_path: String,
) -> Result<(), String> {
    let conn = open_scan_conn(&db_path)?;
    xianyu_core::music::files::clear_song_background(
        &conn,
        std::path::Path::new(&song_backgrounds_root),
        song_path,
    )
}

pub fn save_song_info(
    db_path: String,
    path: String,
    payload_json: String,
) -> Result<String, String> {
    let mut conn = open_scan_conn(&db_path)?;
    let payload: xianyu_core::music::types::SongInfoEditPayload =
        serde_json::from_str(&payload_json).map_err(|e| e.to_string())?;
    xianyu_core::music::files::save_song_info(&mut conn, path, payload)
}

pub fn get_song_detail(db_path: String, path: String) -> Result<String, String> {
    let conn = open_scan_conn(&db_path)?;
    xianyu_core::music::files::get_song_detail(&conn, path)
}

// =========================================================================
// 播放会话（第十二批）
// =========================================================================

use xianyu_core::player::session::global_playback_session;
use xianyu_core::player::types::PlaybackSessionData;

pub fn save_playback_session(db_path: String, session_json: String) -> Result<(), String> {
    let conn = open_stats_conn(&db_path)?;
    let session: PlaybackSessionData =
        serde_json::from_str(&session_json).map_err(|e| e.to_string())?;
    global_playback_session().save_playback_session(&conn, session)
}

pub fn load_playback_session(db_path: String) -> Result<String, String> {
    let conn = open_stats_conn(&db_path)?;
    global_playback_session().load_from_db(&conn)?;
    serde_json::to_string(&global_playback_session().get_playback_session())
        .map_err(|e| e.to_string())
}

pub fn session_get_playback_session(db_path: String) -> Result<String, String> {
    let conn = open_stats_conn(&db_path)?;
    global_playback_session().load_from_db(&conn)?;
    serde_json::to_string(&global_playback_session().get_playback_session())
        .map_err(|e| e.to_string())
}

pub fn session_flush_playback_session(db_path: String) -> Result<(), String> {
    let conn = open_stats_conn(&db_path)?;
    global_playback_session().flush_playback_session(&conn)
}
pub fn update_playback_position(
    db_path: String,
    position_secs: f64,
    is_playing: bool,
) -> Result<(), String> {
    let conn = open_stats_conn(&db_path)?;
    global_playback_session().update_playback_position(&conn, position_secs, is_playing)
}

// =========================================================================
// 工具箱（第十三批）
// =========================================================================

pub fn preview_rename(root_path: String, config_json: String) -> Result<String, String> {
    let config: xianyu_core::toolbox::RenameConfig =
        serde_json::from_str(&config_json).map_err(|e| e.to_string())?;
    let previews = xianyu_core::toolbox::preview_rename(root_path, config)?;
    serde_json::to_string(&previews).map_err(|e| e.to_string())
}

pub fn apply_rename(operations_json: String) -> Result<u32, String> {
    let operations: Vec<xianyu_core::toolbox::RenameOperation> =
        serde_json::from_str(&operations_json).map_err(|e| e.to_string())?;
    xianyu_core::toolbox::apply_rename(operations, None)
}

pub fn refresh_folder_songs(
    db_path: String,
    folder_path: String,
    minimum_duration_seconds: Option<u32>,
    minimum_file_size_bytes: Option<i64>,
) -> Result<String, String> {
    let conn = open_scan_conn(&db_path)?;
    let db_conn = std::sync::Arc::new(std::sync::Mutex::new(conn));
    let cover_cache_dir = xianyu_core::music::scanner::derive_cover_cache_dir(&db_path);
    let songs = xianyu_core::toolbox::refresh_folder_songs(
        db_conn,
        folder_path,
        minimum_duration_seconds,
        minimum_file_size_bytes.map(|v| v.max(0) as u64),
        cover_cache_dir,
    )?;
    serde_json::to_string(&songs).map_err(|e| e.to_string())
}

pub fn resolve_download_full_path(
    directory: String,
    title: String,
    artist: String,
    album: String,
    url: String,
    quality: String,
    keep_source_filename: bool,
    file_name_style: String,
    overwrite_existing: bool,
) -> Result<String, String> {
    xianyu_core::toolbox::resolve_download_full_path(
        directory,
        title,
        artist,
        album,
        url,
        quality,
        keep_source_filename,
        file_name_style,
        overwrite_existing,
        None,
    )
}

// =========================================================================
// AAudio 共享模式 DSP 管线（仅 Android；frb 函数名保留 usb_exclusive 前缀）
// =========================================================================

/// 启动 AAudio 共享模式 DSP 播放（走系统混音器，输出到当前默认设备）。返回设备名或错误信息。
/// `stream_cache_url` = 在线流缓存直读 URL（对齐桌面端 StreamingTempFile 模型，
/// 经 Rust 流缓存 Reader 解码，单上游连接；与预热线程 `stream_cache_begin_url_download`
/// 按 URL 命中同一缓存条目）。`stream_cache_headers` = 直链上游请求头 JSON 对象字符串，
/// 供缓存下载线程冷启动使用。
#[allow(clippy::too_many_arguments)]
pub fn start_usb_exclusive_playback(
    path: String,
    volume: f32,
    start_time_secs: f64,
    is_playing: bool,
    volume_balance_gain: f32,
    equalizer_settings_json: String,
    sound_effect_settings_json: String,
    stream_cache_url: Option<String>,
    stream_cache_headers: Option<String>,
    skip_silence_enabled: bool,
    skip_silence_threshold_db: f32,
    skip_silence_keep_ms: u32,
) -> Result<String, String> {
    let stream_cache_headers: Option<std::collections::HashMap<String, String>> =
        stream_cache_headers.and_then(|s| serde_json::from_str(&s).ok());
    xianyu_core::player::commands::dispatch_playback_command(
        xianyu_core::player::commands::PlaybackCommand::Play {
            path,
            device_id: 0,
            volume,
            start_time_secs,
            is_playing,
            volume_balance_gain,
            equalizer_settings_json,
            sound_effect_settings_json,
            bit_perfect: false,
            dsd_native_passthrough: false,
            shared_mode: true,
            stream_cache_url,
            stream_cache_headers,
            skip_silence_enabled,
            skip_silence_threshold_db,
            skip_silence_keep_ms,
        },
    )
}

pub fn stop_usb_exclusive_playback() {
    xianyu_core::player::commands::dispatch_playback_command(
        xianyu_core::player::commands::PlaybackCommand::Stop,
    )
    .ok();
}

pub fn pause_usb_exclusive() {
    xianyu_core::player::commands::dispatch_playback_command(
        xianyu_core::player::commands::PlaybackCommand::Pause,
    )
    .ok();
}

pub fn resume_usb_exclusive() {
    xianyu_core::player::commands::dispatch_playback_command(
        xianyu_core::player::commands::PlaybackCommand::Resume,
    )
    .ok();
}

pub fn seek_usb_exclusive(time_secs: f64, is_playing: bool) {
    xianyu_core::player::commands::dispatch_playback_command(
        xianyu_core::player::commands::PlaybackCommand::Seek {
            time_secs,
            is_playing,
        },
    )
    .ok();
}

pub fn set_usb_exclusive_volume(volume: f32) {
    xianyu_core::player::commands::dispatch_playback_command(
        xianyu_core::player::commands::PlaybackCommand::SetVolume(volume),
    )
    .ok();
}

pub fn set_usb_exclusive_volume_balance_gain(gain: f32) {
    xianyu_core::player::commands::dispatch_playback_command(
        xianyu_core::player::commands::PlaybackCommand::SetVolumeBalanceGain(gain),
    )
    .ok();
}

pub fn set_usb_exclusive_equalizer(settings_json: String) -> Result<(), String> {
    xianyu_core::player::commands::dispatch_playback_command(
        xianyu_core::player::commands::PlaybackCommand::SetEqualizer(settings_json),
    )
    .map(|_| ())
}

pub fn set_usb_exclusive_sound_effect(settings_json: String) -> Result<(), String> {
    xianyu_core::player::commands::dispatch_playback_command(
        xianyu_core::player::commands::PlaybackCommand::SetSoundEffect(settings_json),
    )
    .map(|_| ())
}

pub fn get_usb_exclusive_device_info() -> String {
    xianyu_core::player::output::get_exclusive_device_info()
}

pub fn get_usb_exclusive_position_secs() -> f64 {
    xianyu_core::player::output::get_exclusive_position_secs()
}

/// 运行时切换跳过静音：静音段只保留 `keep_ms`，多出来的丢掉。
/// 位置上报会把丢掉的时长加回去，所以进度条仍按原曲时间轴走。
pub fn set_usb_exclusive_skip_silence(
    enabled: bool,
    threshold_db: f32,
    keep_ms: u32,
) {
    xianyu_core::player::commands::dispatch_playback_command(
        xianyu_core::player::commands::PlaybackCommand::SetSkipSilence {
            enabled,
            threshold_db,
            keep_ms,
        },
    )
    .ok();
}

/// 预排下一首：格式与当前流一致时，当前曲播完直接接上（无缝），
/// 不一致或准备失败会自动退回普通切歌，不需要前端处理。
pub fn set_usb_exclusive_next(
    path: String,
    stream_cache_url: Option<String>,
    stream_cache_headers_json: Option<String>,
) {
    xianyu_core::player::commands::dispatch_playback_command(
        xianyu_core::player::commands::PlaybackCommand::SetNext {
            path,
            stream_cache_url,
            stream_cache_headers_json,
        },
    )
    .ok();
}

/// 取消预排（手动切歌/插队/seek 越界时调用）。
pub fn cancel_usb_exclusive_next() {
    xianyu_core::player::commands::dispatch_playback_command(
        xianyu_core::player::commands::PlaybackCommand::CancelNext,
    )
    .ok();
}

/// 设置曲间交叉淡入淡出时长（毫秒，0 = 关闭）。运行期可改，不用重启管线。
pub fn set_usb_exclusive_crossfade(ms: u32) {
    xianyu_core::player::commands::dispatch_playback_command(
        xianyu_core::player::commands::PlaybackCommand::SetCrossfade(ms),
    )
    .ok();
}

/// 取出并清空当前管线的诊断信息（seek/拼接/交叉/跳过静音等关键事件）。
///
/// 供前端在排查「无缝/淡入淡出/跳静音有没有真的生效」时打日志用。
pub fn take_usb_exclusive_pipeline_diag() -> String {
    if xianyu_core::player::output::is_exclusive_active() {
        return xianyu_core::player::output::take_exclusive_pipeline_diag();
    }
    String::new()
}

/// 下载在线歌曲真实音源直链到指定路径（流式写入 + QMC2/CENC 解密），返回最终路径。
///
/// - `headers_json`：可选 HTTP 头 JSON（对象）
/// - `ekey`：可选 QMC2 加密 key（base64）
/// - `cek`：可选 CENC 内容密钥（32 位 hex，如网易 dolby 流），与 `ekey` 互斥
pub async fn download_online_song(
    url: String,
    dest_path: String,
    ekey: Option<String>,
    cek: Option<String>,
    headers_json: String,
) -> Result<String, String> {
    let headers: std::collections::HashMap<String, String> = if headers_json.trim().is_empty() {
        std::collections::HashMap::new()
    } else {
        serde_json::from_str(&headers_json).map_err(|e| e.to_string())?
    };
    xianyu_core::toolbox::download_online_song(url, dest_path, ekey, cek, Some(headers)).await
}

/// 汽水原生播放取流（lx://qs）：track_v2 → 按品质选档 → PlayAuth→CEK。
/// 返回 JSON：{"url","quality","bitrate","size","headers":{"User-Agent"},"cek"?}
/// （cek 解出失败时为 null，上层按普通直链处理/走换源）
pub async fn resolve_qs_play(track_id: String, quality: String) -> Result<String, String> {
    let payload = xianyu_core::music::lx_search::qs_resolve_play(&track_id, &quality).await?;
    let cek = if payload.play_auth.is_empty() {
        None
    } else {
        xianyu_core::music::lx_search::qs_play_auth_to_cek(&payload.play_auth).ok()
    };
    let result = serde_json::json!({
        "url": payload.url,
        "quality": payload.quality,
        "bitrate": payload.bitrate,
        "size": payload.size,
        "headers": {"User-Agent": xianyu_core::music::lx_search::QS_UA},
        "cek": cek,
    });
    Ok(result.to_string())
}

pub fn decrypt_qmc_file_standalone(
    file_path: String,
    ekey: Option<String>,
) -> Result<String, String> {
    xianyu_core::toolbox::decrypt_qmc_file_standalone(file_path, ekey)
}

pub async fn finalize_download_extras(request_json: String) -> Result<String, String> {
    let request: xianyu_core::toolbox::FinalizeDownloadExtrasRequest =
        serde_json::from_str(&request_json).map_err(|e| e.to_string())?;
    let result = xianyu_core::toolbox::finalize_download_extras(request).await?;
    serde_json::to_string(&result).map_err(|e| e.to_string())
}

pub async fn read_download_history(data_dir: String) -> Result<String, String> {
    xianyu_core::toolbox::read_download_history(std::path::Path::new(&data_dir)).await
}

pub async fn write_download_history(data_dir: String, content: String) -> Result<(), String> {
    xianyu_core::toolbox::write_download_history(std::path::Path::new(&data_dir), content).await
}

pub async fn fetch_announcement() -> Result<String, String> {
    xianyu_core::toolbox::fetch_announcement().await
}

// =========================================================================
// 插件 / 识曲（第十四批）
// =========================================================================

pub fn read_plugin_file(path: String) -> Result<String, String> {
    xianyu_core::plugins::read_plugin_file(path)
}

pub async fn proxy_image(url: String, referer: Option<String>) -> Result<String, String> {
    xianyu_core::plugins::proxy_image(url, referer).await
}

pub fn read_image_base64(path: String) -> Result<String, String> {
    xianyu_core::plugins::read_image_base64(path)
}

pub async fn download_video_to_cache(
    cache_dir: String,
    url: String,
    headers: Option<std::collections::HashMap<String, String>>,
) -> Result<String, String> {
    xianyu_core::plugins::download_video_to_cache(cache_dir, url, headers).await
}

pub async fn remove_cached_background_video(cache_dir: String, path: String) -> Result<(), String> {
    xianyu_core::plugins::remove_cached_background_video(cache_dir, path).await
}

// =========================================================================
// 宿主端平台签名/加密 + 兜底模块验签（移植自桌面端 host_crypto / fallback_verify）
// 供插件脚本 / 前端调用，对齐桌面端同名 Tauri 命令。
// =========================================================================

pub fn host_zzc_sign(text: String) -> String {
    xianyu_core::host_crypto::zzc_sign(&text)
}

pub fn host_kugou_sign(params: String, platform: String, body: Option<String>) -> String {
    xianyu_core::host_crypto::kugou_sign(&params, &platform, body.as_deref().unwrap_or(""))
}

pub fn host_kugou_request_key() -> String {
    xianyu_core::host_crypto::host_kugou_request_key()
}

pub fn host_migu_sign(text: String, time: String) -> String {
    let (sign, device_id) = xianyu_core::host_crypto::migu_sign(&text, &time);
    serde_json::json!({ "sign": sign, "deviceId": device_id }).to_string()
}

pub fn host_linuxapi_encrypt(payload: String) -> String {
    xianyu_core::host_crypto::linuxapi_encrypt(&payload)
}

pub fn host_weapi_encrypt(payload: String) -> String {
    let (params, enc_sec_key) = xianyu_core::host_crypto::weapi_encrypt(&payload);
    serde_json::json!({ "params": params, "encSecKey": enc_sec_key }).to_string()
}

pub fn host_sha256_hex(text: String) -> String {
    xianyu_core::host_crypto::sha256_hex(&text)
}

/// 校验服务端下发的兜底配置签名（ed25519，双公钥槽位）。
/// `key_id` 为响应携带的 keyId（可选）：已知 keyId 仅对该槽位严格验签，
/// 缺失/未知则遍历槽位；签名有效且 keyId 未知时返回 key_unknown=true
/// （Dart 层采纳配置并上报 FallbackConfigKeyUnknown 事件）。
pub fn verify_fallback_config_signature(
    config_json: String,
    signature: String,
    key_id: Option<String>,
) -> Result<String, String> {
    let result = xianyu_core::fallback_verify::verify_fallback_config_signature(
        &config_json,
        &signature,
        key_id.as_deref(),
    )?;
    serde_json::to_string(&result).map_err(|e| e.to_string())
}

/// 校验服务端 check_beta_access 响应签名（ed25519）。返回 true 表示响应可信。
pub fn verify_beta_access_signature(
    device_id: String,
    allowed: bool,
    pending: bool,
    exp: i64,
    signature: String,
) -> Result<bool, String> {
    xianyu_core::fallback_verify::verify_beta_access_signature(
        &device_id,
        allowed,
        pending,
        exp,
        &signature,
    )
}

// =========================================================================
// 插件引擎（QuickJS 沙箱，移植自桌面端 plugin_host）
// =========================================================================

pub fn plugin_engine_init(data_dir: String) -> Result<(), String> {
    xianyu_core::plugin_host::global_engine(&data_dir);
    Ok(())
}

pub async fn plugin_engine_load_lx(
    data_dir: String,
    plugin_id: String,
    script: String,
    script_info_json: String,
) -> Result<String, String> {
    let engine = xianyu_core::plugin_host::global_engine(&data_dir);
    let result = engine.load_lx(&plugin_id, &script, &script_info_json).await;
    serde_json::to_string(&result).map_err(|e| e.to_string())
}

pub async fn plugin_engine_load_musicfree(
    data_dir: String,
    plugin_id: String,
    script: String,
    user_vars_json: String,
) -> Result<String, String> {
    let engine = xianyu_core::plugin_host::global_engine(&data_dir);
    let result = engine
        .load_musicfree(&plugin_id, &script, &user_vars_json)
        .await;
    serde_json::to_string(&result).map_err(|e| e.to_string())
}

pub async fn plugin_engine_call(
    data_dir: String,
    plugin_id: String,
    method: String,
    args_json: String,
    user_vars_json: Option<String>,
    timeout_ms: u64,
) -> Result<String, String> {
    let engine = xianyu_core::plugin_host::global_engine(&data_dir);
    let result = engine
        .call(
            &plugin_id,
            &method,
            &args_json,
            user_vars_json.as_deref(),
            timeout_ms,
        )
        .await;
    serde_json::to_string(&result).map_err(|e| e.to_string())
}

pub async fn plugin_engine_destroy(data_dir: String, plugin_id: String) -> Result<(), String> {
    let engine = xianyu_core::plugin_host::global_engine(&data_dir);
    engine.unload(&plugin_id).await;
    Ok(())
}

pub async fn plugin_engine_destroy_all(data_dir: String) -> Result<(), String> {
    let engine = xianyu_core::plugin_host::global_engine(&data_dir);
    engine.unload_all().await;
    Ok(())
}

pub fn cancel_recognize_system_audio() -> Result<(), String> {
    xianyu_core::recognize::cancel_recognize_system_audio()
}

pub async fn recognize_with_pcm(pcm: Vec<u8>) -> Result<String, String> {
    let resp = xianyu_core::recognize::recognize_with_pcm(pcm).await?;
    serde_json::to_string(&resp).map_err(|e| e.to_string())
}

// =========================================================================
// 在线播放流式缓存（常规 → 存储空间）
// 与桌面端 SettingsGeneral 的「存储空间」分组对齐。
// =========================================================================

pub fn set_stream_cache_max_size_bytes(bytes: u64) {
    xianyu_core::player::stream_cache::set_max_cache_size(bytes);
}

pub fn stream_cache_current_bytes() -> u64 {
    xianyu_core::player::stream_cache::current_cache_size()
}

pub fn stream_cache_max_bytes() -> u64 {
    xianyu_core::player::stream_cache::max_cache_size()
}

pub fn clear_stream_cache() {
    xianyu_core::player::stream_cache::clear_all();
}

// =========================================================================
// 统计分布 / 重置（对齐桌面端 statistics）
// =========================================================================

pub fn stats_get_quality_distribution(db_path: String) -> Result<String, String> {
    let conn = open_stats_conn(&db_path)?;
    let v = xianyu_core::statistics::get_quality_distribution(&conn)?;
    serde_json::to_string(&v).map_err(|e| e.to_string())
}

pub fn stats_get_format_distribution(db_path: String) -> Result<String, String> {
    let conn = open_stats_conn(&db_path)?;
    let v = xianyu_core::statistics::get_format_distribution(&conn)?;
    serde_json::to_string(&v).map_err(|e| e.to_string())
}

pub fn stats_get_library_stats(db_path: String) -> Result<String, String> {
    let conn = open_stats_conn(&db_path)?;
    let v = xianyu_core::statistics::get_library_stats(&conn)?;
    serde_json::to_string(&v).map_err(|e| e.to_string())
}

pub fn stats_reset_local_statistics(db_path: String) -> Result<(), String> {
    let conn = open_stats_conn(&db_path)?;
    xianyu_core::statistics::reset_local_statistics(&conn)
}

// =========================================================================
// 收藏 / 近期目录（对齐桌面端 get_favorite_*/get_recent_*）
// =========================================================================

pub fn stats_get_favorite_artist_catalog(
    db_path: String,
    favorite_paths: Vec<String>,
) -> Result<String, String> {
    let conn = open_stats_conn(&db_path)?;
    let v = xianyu_core::statistics::get_favorite_artist_catalog(&conn, favorite_paths)?;
    serde_json::to_string(&v).map_err(|e| e.to_string())
}

pub fn stats_get_favorite_album_catalog(
    db_path: String,
    favorite_paths: Vec<String>,
) -> Result<String, String> {
    let conn = open_stats_conn(&db_path)?;
    let v = xianyu_core::statistics::get_favorite_album_catalog(&conn, favorite_paths)?;
    serde_json::to_string(&v).map_err(|e| e.to_string())
}

pub fn stats_get_favorite_song_paths_view(
    db_path: String,
    favorite_paths: Vec<String>,
    query: Option<String>,
    sort_mode: String,
    detail_filter_type: Option<String>,
    detail_filter_value: Option<String>,
) -> Result<String, String> {
    let sort: xianyu_core::statistics::SongPathSortMode =
        serde_json::from_str(&sort_mode).map_err(|e| e.to_string())?;
    let conn = open_stats_conn(&db_path)?;
    let v = xianyu_core::statistics::get_favorite_song_paths_view(
        &conn,
        favorite_paths,
        query,
        sort,
        detail_filter_type,
        detail_filter_value,
    )?;
    serde_json::to_string(&v).map_err(|e| e.to_string())
}

pub fn stats_get_recent_album_catalog(
    db_path: String,
    recent_entries_json: String,
) -> Result<String, String> {
    let entries: Vec<xianyu_core::statistics::RecentHistoryImportEntry> =
        serde_json::from_str(&recent_entries_json).map_err(|e| e.to_string())?;
    let conn = open_stats_conn(&db_path)?;
    let v = xianyu_core::statistics::get_recent_album_catalog(&conn, entries)?;
    serde_json::to_string(&v).map_err(|e| e.to_string())
}

pub fn stats_get_recent_song_paths_view(
    db_path: String,
    recent_entries_json: String,
    query: Option<String>,
    sort_mode: String,
) -> Result<String, String> {
    let entries: Vec<xianyu_core::statistics::RecentHistoryImportEntry> =
        serde_json::from_str(&recent_entries_json).map_err(|e| e.to_string())?;
    let sort: xianyu_core::statistics::SongPathSortMode =
        serde_json::from_str(&sort_mode).map_err(|e| e.to_string())?;
    let conn = open_stats_conn(&db_path)?;
    let v = xianyu_core::statistics::get_recent_song_paths_view(&conn, entries, query, sort)?;
    serde_json::to_string(&v).map_err(|e| e.to_string())
}

pub fn stats_get_recent_playlist_catalog(
    playlists_json: String,
    recent_entries_json: String,
) -> Result<String, String> {
    let playlists: Vec<xianyu_core::statistics::PlaylistImportItem> =
        serde_json::from_str(&playlists_json).map_err(|e| e.to_string())?;
    let entries: Vec<xianyu_core::statistics::RecentHistoryImportEntry> =
        serde_json::from_str(&recent_entries_json).map_err(|e| e.to_string())?;
    let v = xianyu_core::statistics::get_recent_playlist_catalog(playlists, entries)?;
    serde_json::to_string(&v).map_err(|e| e.to_string())
}

// =========================================================================
// 封面缓存清理（对齐桌面端 music::covers::clear_cover_cache）
// =========================================================================

pub fn clear_cover_cache(cache_dir: String) -> Result<(), String> {
    xianyu_core::music::covers::clear_no_cover_negative_cache();
    xianyu_core::music::covers::clear_cover_cache(std::path::Path::new(&cache_dir))
}

// =========================================================================
// LX 音源解析辅助（对齐桌面端 get_lx_cover / 换源 / 缓存清理）
// =========================================================================

pub async fn get_lx_cover(song_info_json: String) -> Result<String, String> {
    let song_info: LxUrlSongInfo =
        serde_json::from_str(&song_info_json).map_err(|e| e.to_string())?;
    let url = xianyu_core::music::url_resolver::get_lx_cover(song_info).await?;
    serde_json::to_string(&url).map_err(|e| e.to_string())
}

pub async fn clear_lx_url_cache() -> Result<(), String> {
    xianyu_core::music::url_resolver::clear_lx_url_cache().await
}

pub async fn clear_lx_all_cache() -> Result<(), String> {
    if xianyu_core::music::url_resolver::clear_lx_url_cache()
        .await
        .is_err()
    {
        return Err("清除 URL 缓存失败".to_string());
    }
    xianyu_core::music::lx_search::clear_lx_all_cache().await
}

pub async fn find_alternative_lx_source(
    song_name: String,
    song_artist: String,
    song_duration: f64,
    failed_sources_json: String,
) -> Result<String, String> {
    let failed_sources: Vec<String> =
        serde_json::from_str(&failed_sources_json).map_err(|e| e.to_string())?;
    let result = xianyu_core::music::url_resolver::find_alternative_lx_source(
        song_name,
        song_artist,
        song_duration,
        failed_sources,
    )
    .await?;
    serde_json::to_string(&result).map_err(|e| e.to_string())
}

// =========================================================================
// 远程源管理增强（对齐桌面端 test_remote_source / precache / list_directory）
// =========================================================================

pub async fn test_remote_source(source_json: String) -> Result<String, String> {
    #[derive(serde::Deserialize)]
    #[serde(rename_all = "camelCase")]
    struct TestInput {
        id: Option<String>,
        name: String,
        provider: String,
        base_url: String,
        username: Option<String>,
        password: Option<String>,
        root_path: Option<String>,
    }
    let input: TestInput = serde_json::from_str(&source_json).map_err(|e| e.to_string())?;
    if input.provider != "webdav" {
        return Err("第一版仅支持 WebDAV".to_string());
    }
    let creds = xianyu_core::remote::types::RemoteSourceCredentials {
        id: input.id.unwrap_or_else(|| "test".to_string()),
        name: input.name,
        provider: input.provider,
        base_url: input.base_url.trim().trim_end_matches('/').to_string(),
        username: input.username,
        password: input.password,
        root_path: input.root_path.unwrap_or_else(|| "/".to_string()),
        enabled: true,
        last_sync_at: None,
        last_sync_error: None,
        created_at: xianyu_core::remote::now_seconds(),
        updated_at: xianyu_core::remote::now_seconds(),
    };
    match xianyu_core::remote::webdav::test_connection(&creds).await {
        Ok(()) => Ok(serde_json::json!({ "ok": true, "message": "连接成功" }).to_string()),
        Err(error) => Ok(serde_json::json!({ "ok": false, "message": error }).to_string()),
    }
}

pub async fn precache_remote_song(
    db_path: String,
    cache_root: String,
    remote_uri: String,
) -> Result<(), String> {
    if !xianyu_core::remote::cache::is_remote_uri(&remote_uri) {
        return Ok(());
    }
    let db_conn = std::sync::Arc::new(std::sync::Mutex::new(open_scan_conn(&db_path)?));
    xianyu_core::remote::cache::ensure_cached_path(
        std::path::Path::new(&cache_root),
        db_conn,
        &remote_uri,
    )
    .await
    .map(|_| ())
}

pub async fn list_remote_directory(
    db_path: String,
    source_id: String,
    path: String,
) -> Result<String, String> {
    let conn = open_scan_conn(&db_path)?;
    let source = xianyu_core::remote::repository::get_source(&conn, &source_id)?;
    let entries = xianyu_core::remote::webdav::list_directory(
        xianyu_core::remote::webdav::shared_client(),
        &source,
        &path,
    )
    .await?;
    serde_json::to_string(&entries).map_err(|e| e.to_string())
}

pub async fn transcode_audio_to_wav(
    db_path: String,
    cache_root: String,
    src_path: String,
) -> Result<String, String> {
    let outcome = xianyu_core::player::transcode::transcode_to_wav(
        &db_path,
        std::path::Path::new(&cache_root),
        &src_path,
    )
    .await?;
    serde_json::to_string(&outcome).map_err(|e| e.to_string())
}

// =========================================================================
// 下载工具链（对齐桌面端 probe_url_size / write_text / fetch_image /
// embed_metadata / finalize_extras）
// =========================================================================

pub async fn probe_url_size(url: String) -> Result<String, String> {
    let info = xianyu_core::toolbox::probe_url_size(url).await?;
    serde_json::to_string(&info).map_err(|e| e.to_string())
}

pub async fn write_text_file(content: String, dest_path: String) -> Result<String, String> {
    xianyu_core::toolbox::write_text_file(content, dest_path).await
}

pub async fn fetch_image_bytes(url: String) -> Result<String, String> {
    let img = xianyu_core::toolbox::fetch_image_bytes(url).await?;
    serde_json::to_string(&img).map_err(|e| e.to_string())
}

pub async fn embed_audio_metadata(request_json: String) -> Result<(), String> {
    let request: xianyu_core::music::tags::EmbedMetadataRequest =
        serde_json::from_str(&request_json).map_err(|e| e.to_string())?;
    xianyu_core::toolbox::embed_audio_metadata(request).await
}

// =========================================================================
// 曲库 / 文件 / 下载管理补齐（对齐桌面端 library/files/toolbox）
// =========================================================================

pub fn is_directory(path: String) -> bool {
    xianyu_core::music::files::is_directory(path)
}

pub fn save_artist_avatar(
    db_path: String,
    covers_root: String,
    artist_id: i64,
    image_path: String,
    write_to_tags: bool,
) -> Result<String, String> {
    let conn = open_scan_conn(&db_path)?;
    xianyu_core::music::files::save_artist_avatar(
        &conn,
        std::path::Path::new(&covers_root),
        artist_id,
        image_path,
        write_to_tags,
    )
}

pub fn get_library_song_paths_for_all_view(
    db_path: String,
    query: Option<String>,
    artist_filter: Option<String>,
    album_filter: Option<String>,
    sort_mode: String,
) -> Result<String, String> {
    let mode: xianyu_core::music::library::LibrarySongSortMode =
        serde_json::from_str(&sort_mode).map_err(|e| e.to_string())?;
    let conn = open_scan_conn(&db_path)?;
    let paths = xianyu_core::music::library::get_library_song_paths_for_all_view(
        &conn,
        query,
        artist_filter,
        album_filter,
        mode,
    )?;
    serde_json::to_string(&paths).map_err(|e| e.to_string())
}

pub fn scan_library(
    db_path: String,
    minimum_duration_seconds: Option<u32>,
    minimum_file_size_bytes: Option<i64>,
) -> Result<String, String> {
    let conn = open_scan_conn(&db_path)?;
    let shared = std::sync::Arc::new(std::sync::Mutex::new(conn));
    let cover_cache_dir = xianyu_core::music::scanner::derive_cover_cache_dir(&db_path);
    let songs = xianyu_core::music::library::scan_library(
        shared,
        minimum_duration_seconds,
        minimum_file_size_bytes.map(|v| v.max(0) as u64),
        cover_cache_dir,
    )?;
    serde_json::to_string(&songs).map_err(|e| e.to_string())
}

pub fn get_folder_children(db_path: String, folder_path: String) -> Result<String, String> {
    let conn = open_scan_conn(&db_path)?;
    let nodes = xianyu_core::music::library::get_folder_children(&conn, folder_path)?;
    serde_json::to_string(&nodes).map_err(|e| e.to_string())
}

pub fn get_folder_first_song(db_path: String, folder_path: String) -> Result<String, String> {
    let conn = open_scan_conn(&db_path)?;
    let path = xianyu_core::music::scanner::find_first_song_in_folder(&conn, &folder_path);
    serde_json::to_string(&path).map_err(|e| e.to_string())
}

pub fn create_folder(parent_path: String, folder_name: String) -> Result<String, String> {
    xianyu_core::music::files::create_folder(parent_path, folder_name)
}

pub fn delete_folder(path: String) -> Result<(), String> {
    xianyu_core::music::files::delete_folder(path)
}

pub fn move_file_to_folder(
    db_path: String,
    source_path: String,
    target_folder: String,
) -> Result<(), String> {
    let mut conn = open_scan_conn(&db_path)?;
    xianyu_core::music::files::move_file_to_folder(&mut conn, source_path, target_folder)
}

pub fn batch_move_music_files(
    db_path: String,
    paths: Vec<String>,
    target_folder: String,
) -> Result<String, String> {
    let mut conn = open_scan_conn(&db_path)?;
    let result = xianyu_core::music::files::batch_move_music_files(&mut conn, paths, target_folder)?;
    serde_json::to_string(&result).map_err(|e| e.to_string())
}

pub fn move_music_file(db_path: String, old_path: String, new_path: String) -> Result<(), String> {
    let mut conn = open_scan_conn(&db_path)?;
    xianyu_core::music::files::move_music_file(&mut conn, old_path, new_path)
}

pub fn delete_music_file(path: String) -> Result<(), String> {
    xianyu_core::music::files::delete_music_file(path)
}

pub fn remove_songs_from_history_and_statistics(
    db_path: String,
    song_paths: Vec<String>,
) -> Result<(), String> {
    let mut conn = open_stats_conn(&db_path)?;
    xianyu_core::statistics::remove_songs_from_history_and_statistics(&mut conn, song_paths)
}

pub fn resolve_download_path(
    directory: String,
    file_name: String,
    overwrite_existing: bool,
) -> Result<String, String> {
    xianyu_core::toolbox::resolve_download_path(directory, file_name, overwrite_existing)
}

pub fn build_download_basename(
    title: String,
    artist: String,
    album: String,
    file_name_style: String,
) -> String {
    xianyu_core::toolbox::build_download_basename(title, artist, album, file_name_style)
}

pub async fn save_download_bytes(data: Vec<u8>, dest_path: String) -> Result<String, String> {
    xianyu_core::toolbox::save_download_bytes(data, dest_path).await
}

pub async fn save_download_lyrics(content: String, dest_path: String) -> Result<String, String> {
    xianyu_core::toolbox::save_download_lyrics(content, dest_path).await
}

// =========================================================================
// 流缓存增强（对齐桌面端 get_stream_cache_info/is_stream_cached/
// copy_stream_cache/wait_stream_complete）
// =========================================================================

pub fn get_stream_cache_info() -> String {
    serde_json::json!({
        "current": xianyu_core::player::stream_cache::current_cache_size(),
        "max": xianyu_core::player::stream_cache::max_cache_size(),
    })
    .to_string()
}

pub fn is_stream_cached(url: String) -> bool {
    xianyu_core::player::stream_cache::is_url_cached(&url)
}

pub fn copy_stream_cache(url: String, dest_path: String) -> Result<u64, String> {
    xianyu_core::player::stream_cache::copy_cache_to(&url, &dest_path)
}

pub async fn wait_stream_complete(url: String, timeout_secs: u64) -> bool {
    tokio::task::spawn_blocking(move || {
        xianyu_core::player::stream_cache::wait_url_complete(&url, timeout_secs)
    })
    .await
    .unwrap_or(false)
}

/// 设置流缓存持久化目录。须在首次触碰流缓存前调用
/// （默认 temp_dir 在 Android 不可持久，对齐桌面端 set_stream_cache_dir）。
pub fn set_stream_cache_dir(path: String) {
    xianyu_core::player::stream_cache::set_cache_dir_override(path);
}

/// 查询 URL 缓存状态，返回 JSON：
/// `{"exists":bool,"complete":bool,"failed":bool,"downloaded":u64,"total":u64|null}`。
pub fn stream_cache_url_status(url: String) -> String {
    let s = xianyu_core::player::stream_cache::url_cache_status(&url);
    serde_json::json!({
        "exists": s.exists,
        "complete": s.complete,
        "failed": s.failed,
        "downloaded": s.downloaded_bytes,
        "total": s.total_bytes,
    })
    .to_string()
}

/// 启动/复用该 URL 的流式下载（代理预热缓存写入）。
/// `headers` 为 JSON 对象字符串（上游请求头，含 Referer/Cookie/UA 等）。
pub fn stream_cache_begin_url_download(url: String, headers: String) -> Result<(), String> {
    let map: std::collections::HashMap<String, String> =
        serde_json::from_str(&headers).unwrap_or_default();
    xianyu_core::player::stream_cache::begin_url_download(&url, &map)
}

/// 按区间读取缓存内容（阻塞至该区间有数据或下载结束）。
/// 返回空字节串表示 EOF（完成/失败/无缓存）。
pub async fn stream_cache_read_url(
    url: String,
    offset: u64,
    max_len: u32,
) -> Result<Vec<u8>, String> {
    tokio::task::spawn_blocking(move || {
        xianyu_core::player::stream_cache::read_url_range(&url, offset, max_len)
    })
    .await
    .map_err(|e| format!("读取流缓存失败: {}", e))
}

// =========================================================================
// 响度目标设置（对齐桌面端 update_loudness_settings）
// =========================================================================

pub fn update_loudness_settings(
    db_path: String,
    enabled: bool,
    song_id: Option<i64>,
    song_path: Option<String>,
    gain_offset_db: f32,
    prevent_clipping: bool,
) -> Result<String, String> {
    let conn = open_stats_conn(&db_path)?;
    let gain = if enabled {
        if song_id.is_none() || song_path.is_none() {
            return Ok(serde_json::json!({ "enabled": true, "targetGain": 1.0 }).to_string());
        }
        let record = xianyu_core::player::loudness::process_song_on_play(
            &conn,
            song_id.unwrap(),
            song_path.as_ref().unwrap(),
        )?;
        xianyu_core::player::loudness::calculate_playback_gain(&record, gain_offset_db, prevent_clipping)
    } else {
        1.0
    };
    Ok(serde_json::json!({ "enabled": enabled, "targetGain": gain }).to_string())
}

pub fn stats_clear_listen_stats(db_path: String) -> Result<(), String> {
    let conn = open_stats_conn(&db_path)?;
    xianyu_core::statistics::clear_listen_stats(&conn)
}

// =========================================================================
// 插件引擎会话增强（对齐桌面端 store_import / cookie_header_for_domain /
// store_snapshot）
// =========================================================================

pub async fn plugin_engine_store_import(
    data_dir: String,
    payload_json: String,
) -> Result<(), String> {
    #[derive(serde::Deserialize)]
    #[serde(rename_all = "camelCase")]
    struct StoreImportPayload {
        cookies: std::collections::HashMap<String, xianyu_core::plugin_host::CookieEntry>,
        storage: std::collections::HashMap<String, String>,
        #[serde(default)]
        overwrite_cookies: bool,
    }
    let payload: StoreImportPayload =
        serde_json::from_str(&payload_json).map_err(|e| e.to_string())?;
    let engine = xianyu_core::plugin_host::global_engine(&data_dir);
    if payload.overwrite_cookies {
        engine.store().upsert_cookies(payload.cookies);
        engine
            .store()
            .import_local(std::collections::HashMap::new(), payload.storage);
    } else {
        engine
            .store()
            .import_local(payload.cookies, payload.storage);
    }
    Ok(())
}

pub async fn plugin_engine_cookie_header_for_domain(
    data_dir: String,
    domain: String,
) -> Result<String, String> {
    let engine = xianyu_core::plugin_host::global_engine(&data_dir);
    Ok(engine.store().cookie_header_for_domain(&domain))
}

pub async fn plugin_engine_store_snapshot(data_dir: String) -> Result<String, String> {
    let engine = xianyu_core::plugin_host::global_engine(&data_dir);
    let result = serde_json::json!({
        "cookies": engine.store().cookie_snapshot(),
        "storage": engine.store().storage_snapshot(),
    });
    serde_json::to_string(&result).map_err(|e| e.to_string())
}

// =========================================================================
// =========================================================================

use xianyu_core::dlna::types::{parse_device, parse_media};
use xianyu_core::dlna::{DlnaCore, TransportState};

pub async fn dlna_search_devices(timeout_ms: u64) -> Result<String, String> {
    let devices = DlnaCore::shared().search_devices(timeout_ms).await;
    serde_json::to_string(&devices).map_err(|e| e.to_string())
}

pub async fn dlna_cast_set_uri(
    device_json: String,
    media_json: String,
    cover_json: Option<String>,
    title: String,
    artist: String,
    album: String,
    duration_ms: u64,
) -> Result<String, String> {
    let device = parse_device(&device_json)?;
    let media = parse_media(&media_json)?;
    let cover = match cover_json {
        Some(s) => Some(parse_media(&s)?),
        None => None,
    };
    let info = DlnaCore::shared()
        .cast_set_uri(&device, media, cover, None, &title, &artist, &album, duration_ms)
        .await?;
    serde_json::to_string(&info).map_err(|e| e.to_string())
}

pub async fn dlna_cast_play(device_json: String) -> Result<(), String> {
    DlnaCore::shared().cast_play(&parse_device(&device_json)?).await
}

pub async fn dlna_cast_pause(device_json: String) -> Result<(), String> {
    DlnaCore::shared().cast_pause(&parse_device(&device_json)?).await
}

pub async fn dlna_cast_stop(device_json: String) -> Result<(), String> {
    DlnaCore::shared().cast_stop(&parse_device(&device_json)?).await
}

pub async fn dlna_cast_seek(device_json: String, secs: f64) -> Result<(), String> {
    DlnaCore::shared().cast_seek(&parse_device(&device_json)?, secs).await
}

pub async fn dlna_cast_set_volume(device_json: String, percent: u8) -> Result<(), String> {
    DlnaCore::shared()
        .cast_set_volume(&parse_device(&device_json)?, percent)
        .await
}

pub async fn dlna_cast_get_state(device_json: String) -> Result<String, String> {
    let state = DlnaCore::shared()
        .cast_get_state(&parse_device(&device_json)?)
        .await?;
    serde_json::to_string(&state).map_err(|e| e.to_string())
}

pub fn dlna_update_media_token(token: String, payload_json: String) -> Result<bool, String> {
    let payload = parse_media(&payload_json)?;
    Ok(DlnaCore::shared().update_media_token(&token, payload))
}

pub async fn dlna_enable_renderer(friendly_name: String, udn: String) -> Result<u16, String> {
    // 宿主传入的 UDN 可能自带 "uuid:" 前缀，协议层统一裸 UUID，避免 uuid:uuid: 双前缀
    let udn = udn.trim().trim_start_matches("uuid:").to_string();
    DlnaCore::shared()
        .enable_renderer(
            xianyu_core::dlna::RendererConfig {
                friendly_name,
                udn,
            },
            xianyu_core::dlna::bridge::host(),
        )
        .await
}

pub async fn dlna_disable_renderer() -> Result<(), String> {
    DlnaCore::shared().disable_renderer().await;
    xianyu_core::dlna::bridge::reset_playback();
    Ok(())
}

pub fn dlna_renderer_status() -> String {
    let core = DlnaCore::shared();
    let running = core.renderer_running();
    let (friendly_name, port) = core.renderer_info().unwrap_or_default();
    serde_json::json!({
        "running": running,
        "friendlyName": friendly_name,
        "port": port,
    })
    .to_string()
}

pub async fn dlna_dmr_next_command(timeout_ms: u64) -> Option<String> {
    let cmd = DlnaCore::shared().dmr_next_command(timeout_ms).await?;
    serde_json::to_string(&cmd).ok()
}

pub fn dlna_dmr_report_playback(
    state: String,
    position_secs: f64,
    duration_secs: f64,
    volume_percent: u8,
    muted: bool,
) {
    let state = match state.as_str() {
        "playing" => TransportState::Playing,
        "paused" => TransportState::PausedPlayback,
        "stopped" => TransportState::Stopped,
        "transitioning" => TransportState::Transitioning,
        _ => TransportState::NoMedia,
    };
    xianyu_core::dlna::bridge::report_playback(state, position_secs, duration_secs, volume_percent, muted);
}

// =========================================================================
// 网盘业务代理（十盘统一入口，移植自 Server handlers/cloud）
// =========================================================================

/// 网盘业务代理（十盘统一入口）。`req_json` 为 {provider, op, cred, params} JSON；
/// 返回 {result, rotated_cred?} 的 JSON；业务失败 Err(中文文案)。
pub async fn cloud_proxy(req_json: String) -> Result<String, String> {
    let req = xianyu_core::cloud::types::CloudReq::parse(&req_json).map_err(|(_, m)| m)?;
    xianyu_core::cloud::dispatch(req)
        .await
        .map_err(|(_, m)| m)
        .and_then(|v| serde_json::to_string(&v).map_err(|e| e.to_string()))
}

// =========================================================================
// 音质 / 歌单链接单点逻辑（XianYu-Music-Core music/quality + music/playlist_link）
// =========================================================================

/// 歌单分享链接规范化：提取平台与纯歌单 ID。
/// 返回 `{"platform":"netease","id":"123456"}` 的 JSON 字符串；
/// 未提取到 ID 时返回 None（调用方应原样透传输入）。
pub fn normalize_sheet_link_keyword(input: String) -> Option<String> {
    let r = xianyu_core::music::playlist_link::normalize_sheet_link_keyword(&input)?;
    let payload = serde_json::json!({
        "platform": r.platform.as_str(),
        "id": r.id,
    });
    serde_json::to_string(&payload).ok()
}

/// 音质键规范化：trim + 小写 + 去空白 + `-`→`_`，查梯子/别名表。
/// 未知键返回 None。
#[frb(sync)]
pub fn normalize_quality_key(raw: String) -> Option<String> {
    xianyu_core::music::quality::normalize_quality_key(&raw).map(|s| s.to_string())
}

/// 生成插件原生音质尝试序列。
/// `policy` 为 "lower" / "higher" / "pause"（未知值按 lower 处理）；
/// `declared_keys` 为插件声明音质键（空表示未声明）。
#[frb(sync)]
pub fn quality_candidates(preferred: String, policy: String, declared_keys: Vec<String>) -> Vec<String> {
    let p = xianyu_core::music::quality::QualityFallbackPolicy::parse(&policy);
    let refs: Vec<&str> = declared_keys.iter().map(|s| s.as_str()).collect();
    xianyu_core::music::quality::quality_candidates(&preferred, p, &refs)
}

/// 插件错误识别正则常量（Core plugins::error_patterns 三端单点）。
/// `kind` 取值：quality_unsupported / platform_banned / capability /
/// auth_fail / deterministic_failure / quality_banned，未知值返回空表。
/// Watch 引擎创建时按类别拉取一次缓存，失败回退 Dart 内置常量。
#[frb(sync)]
pub fn plugin_error_patterns(kind: String) -> Vec<String> {
    let patterns: &'static [&'static str] = match kind.as_str() {
        "quality_unsupported" => {
            xianyu_core::plugins::error_patterns::quality_unsupported_patterns()
        }
        "platform_banned" => {
            xianyu_core::plugins::error_patterns::platform_banned_patterns()
        }
        "capability" => xianyu_core::plugins::error_patterns::capability_patterns(),
        "auth_fail" => xianyu_core::plugins::error_patterns::auth_fail_patterns(),
        "deterministic_failure" => {
            xianyu_core::plugins::error_patterns::deterministic_failure_patterns()
        }
        "quality_banned" => xianyu_core::plugins::error_patterns::quality_banned_patterns(),
        _ => &[],
    };
    patterns.iter().map(|s| s.to_string()).collect()
}

/// 生成 MusicFree 插件原生音质候选序列（对齐 Mobile
/// `_pluginMusicFreeNativeCandidates`：无损档位后插入 `super`、声明键经
/// 归一比对、declared 为空只取首个候选）。
/// `policy` 为 "lower" / "higher" / "pause"（未知值按 lower 处理）。
#[frb(sync)]
pub fn mf_native_candidates(preferred: String, policy: String, declared_keys: Vec<String>) -> Vec<String> {
    let p = xianyu_core::music::quality::QualityFallbackPolicy::parse(&policy);
    let refs: Vec<&str> = declared_keys.iter().map(|s| s.as_str()).collect();
    xianyu_core::music::quality::mf_native_candidates(&preferred, p, &refs)
}

/// Baka 插件 legacy 音质降级映射（mgg/128k→low 等），未知键返回 None。
#[frb(sync)]
pub fn baka_to_mf_quality(q: String) -> Option<String> {
    xianyu_core::music::quality::baka_to_mf_quality(&q).map(|s| s.to_string())
}

/// 内部规范键 → 插件字符串（`mgg` → `96k`，其余原样）。
#[frb(sync)]
pub fn quality_key_to_plugin_string(q: String) -> String {
    xianyu_core::music::quality::quality_key_to_plugin_string(&q).to_string()
}

/// 梯子排名 → MusicFree 档位（low/standard/high/super），未知键返回 standard。
#[frb(sync)]
pub fn quality_key_to_mf_quality(q: String) -> String {
    xianyu_core::music::quality::quality_key_to_mf_quality(&q).to_string()
}

/// 音质梯子（从低到高）。
#[frb(sync)]
pub fn quality_ladder() -> Vec<String> {
    xianyu_core::music::quality::quality_ladder()
        .iter()
        .map(|s| s.to_string())
        .collect()
}

// =========================================================================
// 分享链接 / 版本号单点逻辑（XianYu-Music-Core cloud/parser + version）
// =========================================================================

/// 分享链接归属识别（Core cloud/parser 统一入口，11 盘正则）。
/// 返回 `{"providerId":"baidu","shareId":"...","passcode":null,"url":"..."}` 的
/// JSON 字符串；未识别返回 None。
#[frb(sync)]
pub fn parse_share_link(raw: String) -> Option<String> {
    let i = xianyu_core::cloud::parser::parse_share_url(&raw)?;
    let payload = serde_json::json!({
        "providerId": i.provider_id,
        "shareId": i.share_id,
        "passcode": i.passcode,
        "url": i.url,
    });
    serde_json::to_string(&payload).ok()
}

/// 从混合文本抽取第一条 URL（照搬桌面 URL_EXTRACTOR：遇空白与
/// `<>\"{}|\\^\`[]` 终止）。未抽取到返回 None。
#[frb(sync)]
pub fn extract_first_url(text: String) -> Option<String> {
    xianyu_core::music::playlist_link::extract_first_url(&text)
}

/// 版本号比较（Core version 单点，对齐 TS compareVersions：
/// prerelease < stable、数值>字符串、缺段补 0）。
/// 返回 a>b → 1，a<b → -1，相等 → 0（对齐 Dart compareVersions 语义）。
#[frb(sync)]
pub fn compare_versions(a: String, b: String) -> i32 {
    match xianyu_core::version::compare_versions(&a, &b) {
        std::cmp::Ordering::Greater => 1,
        std::cmp::Ordering::Less => -1,
        std::cmp::Ordering::Equal => 0,
    }
}

// =========================================================================
// 每日推荐算法 DSL 解析单点（XianYu-Music-Core music::recommend）
// =========================================================================

/// 解析每日推荐算法 DSL（Core `recommend::parse_dsl`，对齐 Watch
/// `daily_recommend.dart fromJson` 语义：queries trim 滤空、weight>0 过滤、
/// 空策略报错、top_artist_names 取 3）。
/// 入参为服务端下发的算法 JSON 字符串；解析成功返回归一化结果 JSON 字符串
/// （date/daily_seed/target_count/strategies/exclusions/top_artist_names），
/// JSON 非法或策略过滤后为空返回 None（Dart 端回退本地解析）。
#[frb(sync)]
pub fn parse_recommend_dsl(json: String) -> Option<String> {
    let value: serde_json::Value = serde_json::from_str(&json).ok()?;
    let parsed = xianyu_core::music::recommend::parse_dsl(&value).ok()?;
    let payload = serde_json::json!({
        "date": parsed.date,
        "daily_seed": parsed.daily_seed,
        "target_count": parsed.target_count,
        "strategies": parsed
            .strategies
            .iter()
            .map(|s| serde_json::json!({
                "id": s.id,
                "type": s.strategy_type,
                "weight": s.weight,
                "queries": s.queries,
                "reason": s.reason,
            }))
            .collect::<Vec<_>>(),
        "exclusions": parsed
            .exclusions
            .iter()
            .map(|e| serde_json::json!({"title": e.title, "artist": e.artist}))
            .collect::<Vec<_>>(),
        "top_artist_names": parsed.top_artist_names,
    });
    serde_json::to_string(&payload).ok()
}

// =========================================================================
// 歌词边界规整单点（XianYu-Music-Core music::lyrics::lyric_boundary）
// =========================================================================

/// 规整歌词行时间边界（Core `normalize_line_boundaries` 单点）。
/// 入参为行数组 JSON 字符串（契约：每项 `time_ms`/`end_ms`/`text`/`words`
/// [{`text`,`start`,`end`,`romaji`}]，start/end 单位秒；其余字段原样透传）。
/// JSON 非法返回 None（Dart 端回退本地实现）。
#[frb(sync)]
pub fn normalize_line_boundaries(lines_json: String) -> Option<String> {
    let lines: Vec<serde_json::Value> = serde_json::from_str(&lines_json).ok()?;
    let out = xianyu_core::music::lyrics::normalize_line_boundaries(&lines);
    serde_json::to_string(&out).ok()
}

// =========================================================================
// 歌名/歌手匹配归一化单点（XianYu-Music-Core music::match_norm）
// =========================================================================

/// 强归一：小写 + 删括号段 + 删空白与常见标点（对齐 Watch
/// `daily_recommend._normalizeText`）。
#[frb(sync)]
pub fn strong_norm(text: String) -> String {
    xianyu_core::music::match_norm::strong_norm(&text)
}

/// 取主唱：按 `/`、`、`、`,`、`&` 拆分取首段 trim。
#[frb(sync)]
pub fn first_artist(artist: String) -> String {
    xianyu_core::music::match_norm::first_artist(&artist)
}

/// 松归一：小写 + 删空白与常见分隔/标点（对齐 Watch
/// `player_provider.source._pickMatch` 的 norm）。
#[frb(sync)]
pub fn loose_norm(text: String) -> String {
    xianyu_core::music::match_norm::loose_norm(&text)
}

/// 松匹配：两串松归一相等，或双方长度均 ≥3 且互为包含。
#[frb(sync)]
pub fn loose_contains(a: String, b: String) -> bool {
    xianyu_core::music::match_norm::loose_contains(&a, &b)
}

/// 简单归一：仅 trim + lowercase。
#[frb(sync)]
pub fn simple_norm(text: String) -> String {
    xianyu_core::music::match_norm::simple_norm(&text)
}

// =========================================================================
// 媒体 URL / 请求头规整单点（XianYu-Music-Core music::media_platform）
// =========================================================================

/// 从首个 `https://`（其次 `http://`）起截取并剥尾部脏字符；无前缀 → 空串。
#[frb(sync)]
pub fn media_sanitize_url(raw: String) -> String {
    xianyu_core::music::media_platform::sanitize_media_url(&raw)
}

/// 请求头规整（Core `normalize_media_request_headers` 单点）。
/// `headers_json` 为现有请求头 JSON 对象字符串（null/对象均可）。
/// 返回规整后请求头 JSON 字符串；结果为 null（URL 无效原样返回或处理后头表
/// 为空）或 JSON 非法时返回 None（Dart 端回退本地实现）。
#[frb(sync)]
pub fn media_normalize_request_headers(url: String, headers_json: String) -> Option<String> {
    let cur: serde_json::Value = serde_json::from_str(&headers_json).unwrap_or(serde_json::Value::Null);
    match xianyu_core::music::media_platform::normalize_media_request_headers(&url, &cur) {
        serde_json::Value::Null => None,
        v => serde_json::to_string(&v).ok(),
    }
}

// =========================================================================
// 每日推荐端侧批次工具单点（XianYu-Music-Core music::recommend）
// =========================================================================

/// 指定 UTC 毫秒时间戳的本地日期键 `yyyy-MM-dd`。
#[frb(sync)]
pub fn local_date_key_at_millis(epoch_ms: i64) -> String {
    xianyu_core::music::recommend::local_date_key_at_millis(epoch_ms)
}

/// `"mm:ss"` → 毫秒；格式不符返回 0。
#[frb(sync)]
pub fn interval_to_ms(interval: String) -> i64 {
    xianyu_core::music::recommend::interval_to_ms(&interval)
}

/// `_pickBatch` 种子规则：`dailySeed + batch * 7919`（按位保持 u64 语义，
/// Dart 侧 mulberry32 内部会截断到 32 位）。
#[frb(sync)]
pub fn pick_batch_seed(daily_seed: i64, batch: i64) -> i64 {
    xianyu_core::music::recommend::pick_batch_seed(daily_seed, batch) as i64
}

/// 端侧批次挑选：Fisher-Yates 降序洗牌 + 截断到 `max(1, count)` 条。
/// `items_json` 为候选歌曲 JSON 数组字符串；JSON 非法返回 None。
#[frb(sync)]
pub fn shuffle_picked(items_json: String, seed: i64, count: i64) -> Option<String> {
    let items: Vec<serde_json::Value> = serde_json::from_str(&items_json).ok()?;
    let out = xianyu_core::music::recommend::shuffle_picked(&items, seed as u64, count.max(0) as usize);
    serde_json::to_string(&out).ok()
}

/// 排除键：`strong_norm(title)|strong_norm(first_artist(artist))`。
#[frb(sync)]
pub fn recommend_exclusion_key(title: String, artist: String) -> String {
    xianyu_core::music::recommend::recommend_exclusion_key(&title, &artist)
}

/// 可空语义去重键：任一归一结果为空 → None。
#[frb(sync)]
pub fn recommend_dedup_key(title: String, artist: String) -> Option<String> {
    xianyu_core::music::recommend::recommend_dedup_key(&title, &artist)
}

// =========================================================================
// 封面 URL 纯函数单点（XianYu-Music-Core music::cover_url）
// =========================================================================

/// 网易云图片 ID 加密（picId 异或固定密钥 → MD5 → base64 URL-safe 替换）。
#[frb(sync)]
pub fn encrypt_netease_pic_id(pic_id: String) -> String {
    xianyu_core::music::cover_url::encrypt_netease_pic_id(&pic_id)
}

/// 由网易云 picId 构造封面 URL。
#[frb(sync)]
pub fn netease_pic_id_to_url(pic_id: String) -> String {
    xianyu_core::music::cover_url::netease_pic_id_to_url(&pic_id)
}

/// 构造酷我封面 URL：开头尺寸段替换为目标尺寸并拼主机名；空输入返回 None。
#[frb(sync)]
pub fn build_kuwo_album_cover_url(web_albumpic_short: String, size: u32) -> Option<String> {
    xianyu_core::music::cover_url::build_kuwo_album_cover_url(&web_albumpic_short, size)
}

/// 归一酷我封面 URL：http → https；`*.kuwo.cn` → `img3.kuwo.cn`；`zimg` 直通。
#[frb(sync)]
pub fn normalize_kuwo_cover_url(url: String) -> Option<String> {
    xianyu_core::music::cover_url::normalize_kuwo_cover_url(&url)
}

// =========================================================================
// 简繁转换 / 文件名清洗单点（XianYu-Music-Core s2t + toolbox::rename）
// =========================================================================

/// 简体→繁体单阶段转换（Core `s2t::s2t_convert`，字表作参数）。
/// `word_map_json`/`char_map_json` 为词组映射/单字映射 JSON 对象字符串；
/// 字表键取首字符。两表均空时原样返回（对齐 Dart 短路）。
#[frb(sync)]
pub fn s2t_convert(text: String, word_map_json: String, char_map_json: String) -> String {
    let word_map: std::collections::HashMap<String, String> =
        serde_json::from_str(&word_map_json).unwrap_or_default();
    let raw_char: std::collections::HashMap<String, String> =
        serde_json::from_str(&char_map_json).unwrap_or_default();
    let char_map: std::collections::HashMap<char, char> = raw_char
        .into_iter()
        .filter_map(|(k, v)| Some((k.chars().next()?, v.chars().next()?)))
        .collect();
    xianyu_core::s2t::s2t_convert(&text, &word_map, &char_map)
}

/// 文件名清洗：非法字符 `< > : " / \ | ? *` 逐个替换为 `_`，结果 trim。
#[frb(sync)]
pub fn sanitize_filename(name: String) -> String {
    xianyu_core::toolbox::sanitize_filename(&name)
}

#[cfg(test)]
mod recommend_quality_api_tests {
    use super::*;

    #[test]
    fn mf_native_candidates_inserts_super_after_lossless() {
        let got = mf_native_candidates(
            "320k".into(),
            "higher".into(),
            vec!["320k".into(), "flac".into()],
        );
        // 320k → flac 为无损档位 → 紧随插入 super
        assert_eq!(got, vec!["320k", "flac", "super"]);
    }

    #[test]
    fn mf_native_candidates_filters_by_declared_normalized() {
        let got = mf_native_candidates("320k".into(), "higher".into(), vec!["flac".into()]);
        // flac 为无损档位 → 插入 super（归一 flac 命中声明表）；320k 未声明 → 被过滤
        assert_eq!(got, vec!["flac", "super"]);
    }

    #[test]
    fn mf_native_candidates_empty_declared_takes_first_only() {
        let got = mf_native_candidates("192k".into(), "higher".into(), vec![]);
        // declared 为空 → Dart `take(1)` 语义，只取首个候选（192k 原样透传）
        assert_eq!(got, vec!["192k"]);
    }

    #[test]
    fn parse_recommend_dsl_normalizes_and_fills_defaults() {
        let json = r#"{"strategies":[{"id":"a","type":"fresh","weight":0.5,"queries":[" 晴天 ",""],"reason":"r"},
            {"id":"b","type":"hot","weight":0,"queries":["x"],"reason":""}]}"#;
        let out = parse_recommend_dsl(json.into()).expect("should parse");
        let v: serde_json::Value = serde_json::from_str(&out).unwrap();
        let strategies = v["strategies"].as_array().unwrap();
        assert_eq!(strategies.len(), 1);
        assert_eq!(strategies[0]["queries"][0], "晴天");
        assert_eq!(v["target_count"], 30);
        assert_eq!(v["daily_seed"], 0);
        assert_eq!(v["top_artist_names"].as_array().unwrap().len(), 0);
    }

    #[test]
    fn parse_recommend_dsl_top_artists_take_3() {
        let json = r#"{"profile":{"top_artists":[{"name":"A"},{"name":""},{"name":"B"},{"name":"C"},{"name":"D"}]},"strategies":[{"type":"fresh","weight":1,"queries":["q"]}]}"#;
        let out = parse_recommend_dsl(json.into()).unwrap();
        let v: serde_json::Value = serde_json::from_str(&out).unwrap();
        let names: Vec<&str> = v["top_artist_names"]
            .as_array()
            .unwrap()
            .iter()
            .map(|x| x.as_str().unwrap())
            .collect();
        assert_eq!(names, vec!["A", "B", "C"]);
    }

    #[test]
    fn parse_recommend_dsl_rejects_invalid() {
        assert!(parse_recommend_dsl("not json".into()).is_none());
        assert!(parse_recommend_dsl(r#"{"strategies":[]}"#.into()).is_none());
    }

    #[test]
    fn normalize_line_boundaries_api_roundtrip() {
        let lines = r#"[{"time_ms":1000,"end_ms":1000,"text":"a","words":[]}]"#;
        let out = normalize_line_boundaries(lines.into()).unwrap();
        let v: serde_json::Value = serde_json::from_str(&out).unwrap();
        assert_eq!(v[0]["end_ms"], 6000);
        assert!(normalize_line_boundaries("not json".into()).is_none());
    }

    #[test]
    fn match_norm_api_matches_core() {
        assert_eq!(strong_norm("晴天 (Live)".into()), strong_norm("晴天".into()));
        assert_eq!(first_artist("A、B&C,D".into()), "A");
        assert!(loose_contains("Hello - World".into(), "hello world".into()));
        assert_eq!(simple_norm("  Song  ".into()), "song");
    }

    #[test]
    fn media_url_api_contract() {
        assert_eq!(media_sanitize_url("x https://a.com/1 http://b.com/2".into()), "https://a.com/1 http://b.com/2");
        // 净化失败 → 输入原样（对象 JSON 返回）
        let out = media_normalize_request_headers("not a url".into(), r#"{"A":"b"}"#.into()).unwrap();
        assert!(out.contains("\"A\""));
        // kugou 平台补头
        let out = media_normalize_request_headers(
            "https://service.kugou.com/1.flac".into(),
            "{}".into(),
        )
        .unwrap();
        let v: serde_json::Value = serde_json::from_str(&out).unwrap();
        assert_eq!(v["Referer"], "https://www.kugou.com/");
        // URL 无效且输入头为 null → None（对应 Dart null）
        assert!(media_normalize_request_headers("not a url".into(), "null".into()).is_none());
        // 有效 URL 至少补 Accept
        let out = media_normalize_request_headers("https://example.com/a.flac".into(), "{}".into()).unwrap();
        assert!(out.contains("Accept"));
    }

    #[test]
    fn recommend_tools_api_contract() {
        assert_eq!(pick_batch_seed(42, 3), (42 + 3 * 7919));
        assert_eq!(interval_to_ms("03:05".into()), 185000);
        assert_eq!(interval_to_ms("bad".into()), 0);
        let items = r#"[1,2,3]"#;
        let out = shuffle_picked(items.into(), 7, 2).unwrap();
        let v: serde_json::Value = serde_json::from_str(&out).unwrap();
        assert_eq!(v.as_array().unwrap().len(), 2);
        assert_eq!(recommend_exclusion_key("晴天 (Live)".into(), "A、B".into()), "晴天|a");
        assert!(recommend_dedup_key("".into(), "A".into()).is_none());
    }

    #[test]
    fn cover_url_and_misc_api_contract() {
        assert_eq!(encrypt_netease_pic_id("".into()), "1B2M2Y8AsgTpgAmY7PhCfg==");
        assert_eq!(
            build_kuwo_album_cover_url("/120/abc.jpg".into(), 500).unwrap(),
            "https://img3.kuwo.cn/star/albumcover/500/abc.jpg"
        );
        assert_eq!(
            normalize_kuwo_cover_url("http://img4.kuwo.cn/a.jpg".into()).unwrap(),
            "https://img3.kuwo.cn/a.jpg"
        );
        assert_eq!(sanitize_filename("a<b>c".into()), "a_b_c");
    }

    #[test]
    fn s2t_convert_api_contract() {
        // 两表均空 → 原样返回（短路）
        assert_eq!(s2t_convert("简体".into(), "{}".into(), "{}".into()), "简体");
        // 单字表：简→簡
        assert_eq!(
            s2t_convert("简体".into(), "{}".into(), r#"{"简":"簡"}"#.into()),
            "簡体"
        );
        // 词组优先于单字
        assert_eq!(
            s2t_convert(
                "简体".into(),
                r#"{"简体":"簡體"}"#.into(),
                r#"{"简":"簡"}"#.into()
            ),
            "簡體"
        );
    }
}

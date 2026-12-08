#ifndef VOANISA_CORE_H
#define VOANISA_CORE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Static version string. Do not free.
const char *voanisa_core_version(void);

/// Probes a file and returns a heap-allocated UTF-8 JSON string:
///
///     {"container":"m4a","codec":"aac","recognized":true,"error":null}
///
/// The caller owns the returned string and must release it with
/// voanisa_string_free().
char *voanisa_probe_json(const char *path);

/// Streaming decoder for containers AVFoundation cannot play (Ogg Vorbis,
/// Opus, ...). All PCM is interleaved 32-bit float.
typedef struct VoanisaDecoder VoanisaDecoder;

/// Returns NULL when the file cannot be decoded; ask
/// voanisa_decoder_open_error_json() why.
VoanisaDecoder *voanisa_decoder_open(const char *path);
char *voanisa_decoder_open_error_json(const char *path);

/// JSON: {"container":"ogg","codec":"vorbis","sample_rate":44100,
///        "channels":2,"duration_seconds":213.4}
char *voanisa_decoder_info_json(VoanisaDecoder *decoder);

/// Same JSON as voanisa_decoder_info_json, read from headers only. Used for
/// probing a library without decoding audio.
char *voanisa_stream_info_json(const char *path);

/// Fills `out` with up to `frames * channels` floats. Returns the frames read,
/// 0 at end of stream, or -1 on error (see voanisa_decoder_error_json).
int64_t voanisa_decoder_read(VoanisaDecoder *decoder, float *out, uint32_t frames);
int32_t voanisa_decoder_seek(VoanisaDecoder *decoder, double seconds);
double voanisa_decoder_position(VoanisaDecoder *decoder);
char *voanisa_decoder_error_json(VoanisaDecoder *decoder);
void voanisa_decoder_close(VoanisaDecoder *decoder);

/// Basic tags for containers AVFoundation cannot read. JSON:
///
///     {"ok":true,"data":{"title":...,"artist":...,"album":...,
///      "album_artist":...,"track_number":...,"disc_number":...,
///      "duration_seconds":...}}
char *voanisa_tags_json(const char *path);

/// SHA-256 of the file contents, lowercase hex. JSON:
///
///     {"ok":true,"data":{"hash":"e3b0c442..."}}
char *voanisa_hash_file_json(const char *path);

/// Renders a centred square JPEG cover (`side` x `side`) from any picture the
/// core can decode. JSON:
///
///     {"ok":true,"data":{"source_width":400,"source_height":200,"side":1024}}
char *voanisa_cover_to_file_json(const char *src, const char *out,
                                 uint32_t side, uint32_t quality);

/// Writes the editor's metadata into the audio file. The payload is JSON with
/// optional title/artist/album/album_artist/track_number/disc_number keys;
/// missing or empty values remove those tags.
char *voanisa_write_tags_json(const char *path, const char *payload_json);

/// Writes the attached picture to `out`. JSON:
///
///     {"ok":true,"data":{"written":true,"mime":"image/png"}}
///     {"ok":true,"data":{"written":false}}
char *voanisa_artwork_to_file_json(const char *path, const char *out);

/// SQLite library calls. Every function returns a heap-allocated JSON string:
///
///     {"ok":true,"data":...}
///     {"ok":false,"error":"...","kind":"not_found"}
///
/// The caller owns the returned string and must release it with
/// voanisa_string_free().
/// Writes library.json from SQLite:
///
///     {"ok":true,"data":{"tracks":69,"playlists":1,"albums":0}}
char *voanisa_export_snapshot_json(const char *database, const char *out);

/// Restores library.json into SQLite, skipping rows that already exist.
char *voanisa_import_snapshot_json(const char *json, const char *database);

char *voanisa_tracks_json(const char *path, const char *query);
char *voanisa_schema_version_json(const char *path);
char *voanisa_insert_track_json(const char *path, const char *payload);
char *voanisa_insert_tracks_json(const char *path, const char *payload);
char *voanisa_update_track_json(const char *path, const char *payload);
char *voanisa_delete_track_json(const char *path, const char *id);
char *voanisa_reorder_tracks_json(const char *path, const char *payload);
char *voanisa_sync_tracks_json(const char *path, const char *payload);
char *voanisa_playlists_json(const char *path);
char *voanisa_create_playlist_json(const char *path, const char *payload);
char *voanisa_rename_playlist_json(const char *path, const char *payload);
char *voanisa_delete_playlist_json(const char *path, const char *id);
char *voanisa_set_playlist_tracks_json(const char *path, const char *payload);

/// User-created albums: a name, an optional cover file name and its members.
///
///     {"ok":true,"data":[{"id":"...","name":"...",
///                         "cover_file_name":"...","sort_index":0,
///                         "track_ids":["..."]}]}
char *voanisa_albums_json(const char *path);
char *voanisa_create_album_json(const char *path, const char *payload);
char *voanisa_rename_album_json(const char *path, const char *payload);
char *voanisa_set_album_cover_json(const char *path, const char *payload);
char *voanisa_delete_album_json(const char *path, const char *id);
char *voanisa_set_album_tracks_json(const char *path, const char *payload);
void voanisa_string_free(char *value);

#ifdef __cplusplus
}
#endif

#endif

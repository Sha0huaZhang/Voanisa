use crate::store::{Store, StoreError};
use rusqlite::{params, OptionalExtension};
use serde::{Deserialize, Serialize};
use std::collections::HashSet;
use std::time::{SystemTime, UNIX_EPOCH};

/// A user-created album: a name, an optional cover picture and its members.
///
/// Unlike a playlist, an album is shown in record order (disc, then track
/// number), so only membership is stored; the order is decided when displaying.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct AlbumRecord {
    pub id: String,
    pub name: String,
    /// File name inside the library's album cover folder, if the user picked one.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub cover_file_name: Option<String>,
    pub sort_index: i64,
    pub track_ids: Vec<String>,
}

impl Store {
    pub fn list_albums(&self) -> Result<Vec<AlbumRecord>, StoreError> {
        let rows: Vec<(String, String, Option<String>, i64)> = {
            let mut statement = self.connection().prepare(
                "SELECT id, name, cover_file_name, sort_index
                 FROM albums
                 ORDER BY sort_index, created_at, id",
            )?;
            let rows = statement.query_map([], |row| {
                Ok((
                    row.get::<_, String>(0)?,
                    row.get::<_, String>(1)?,
                    row.get::<_, Option<String>>(2)?,
                    row.get::<_, i64>(3)?,
                ))
            })?;
            rows.collect::<Result<Vec<_>, _>>()?
        };

        let mut albums = Vec::with_capacity(rows.len());
        for (id, name, cover_file_name, sort_index) in rows {
            albums.push(AlbumRecord {
                track_ids: self.album_track_ids(&id)?,
                id,
                name,
                cover_file_name,
                sort_index,
            });
        }
        Ok(albums)
    }

    pub fn create_album(&self, id: &str, name: &str) -> Result<AlbumRecord, StoreError> {
        let name = valid_name(name)?;
        let sort_index: i64 = self.connection().query_row(
            "SELECT COALESCE(MAX(sort_index) + 1, 0) FROM albums",
            [],
            |row| row.get(0),
        )?;
        let created_at = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|duration| duration.as_secs_f64())
            .unwrap_or(0.0);

        self.connection().execute(
            "INSERT INTO albums (id, name, cover_file_name, sort_index, created_at)
             VALUES (?1, ?2, NULL, ?3, ?4)",
            params![id, name, sort_index, created_at],
        )?;

        Ok(AlbumRecord {
            id: id.to_string(),
            name: name.to_string(),
            cover_file_name: None,
            sort_index,
            track_ids: Vec::new(),
        })
    }

    pub fn rename_album(&self, id: &str, name: &str) -> Result<(), StoreError> {
        let name = valid_name(name)?;
        let changed = self.connection().execute(
            "UPDATE albums SET name = ?2 WHERE id = ?1",
            params![id, name],
        )?;

        if changed == 0 {
            Err(StoreError::NotFound)
        } else {
            Ok(())
        }
    }

    /// Points the album at a cover file, or clears it with `None`.
    pub fn set_album_cover(
        &self,
        id: &str,
        cover_file_name: Option<&str>,
    ) -> Result<(), StoreError> {
        let changed = self.connection().execute(
            "UPDATE albums SET cover_file_name = ?2 WHERE id = ?1",
            params![id, cover_file_name],
        )?;

        if changed == 0 {
            Err(StoreError::NotFound)
        } else {
            Ok(())
        }
    }

    pub fn delete_album(&self, id: &str) -> Result<bool, StoreError> {
        let changed = self
            .connection()
            .execute("DELETE FROM albums WHERE id = ?1", [id])?;
        Ok(changed > 0)
    }

    /// Replaces album membership.
    pub fn set_album_tracks(
        &self,
        album_id: &str,
        track_ids: &[String],
    ) -> Result<(), StoreError> {
        let mut seen = HashSet::with_capacity(track_ids.len());
        for id in track_ids {
            if !seen.insert(id) {
                return Err(StoreError::DuplicateTrack);
            }
        }

        let connection = self.connection();
        let exists: Option<i64> = connection
            .query_row("SELECT 1 FROM albums WHERE id = ?1", [album_id], |row| {
                row.get(0)
            })
            .optional()?;
        if exists.is_none() {
            return Err(StoreError::NotFound);
        }

        let transaction = connection.unchecked_transaction()?;
        transaction.execute("DELETE FROM album_items WHERE album_id = ?1", [album_id])?;

        for (position, track_id) in track_ids.iter().enumerate() {
            transaction.execute(
                "INSERT INTO album_items (album_id, track_id, position)
                 VALUES (?1, ?2, ?3)",
                params![album_id, track_id, position as i64],
            )?;
        }

        transaction.commit()?;
        Ok(())
    }

    fn album_track_ids(&self, album_id: &str) -> Result<Vec<String>, StoreError> {
        let mut statement = self.connection().prepare(
            "SELECT track_id
             FROM album_items
             WHERE album_id = ?1
             ORDER BY position",
        )?;
        let rows = statement.query_map([album_id], |row| row.get::<_, String>(0))?;
        rows.collect::<Result<Vec<_>, _>>()
            .map_err(StoreError::from)
    }
}

fn valid_name(name: &str) -> Result<&str, StoreError> {
    let trimmed = name.trim();
    if trimmed.is_empty() {
        Err(StoreError::InvalidAlbumName)
    } else {
        Ok(trimmed)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::library::NewTrack;

    fn track(id: &str) -> NewTrack {
        NewTrack::new(
            id,
            id.to_uppercase(),
            format!("{id}.mp3"),
            format!("hash-{id}"),
            0.0,
        )
    }

    #[test]
    fn create_list_rename_and_delete() {
        let store = Store::open_in_memory().expect("open store");

        let created = store.create_album("a1", "  Autumn  ").expect("create first");
        assert_eq!(created.name, "Autumn");
        assert_eq!(created.sort_index, 0);
        assert!(created.track_ids.is_empty());
        assert_eq!(created.cover_file_name, None);

        let second = store.create_album("a2", "Winter").expect("create second");
        assert_eq!(second.sort_index, 1);
        assert_eq!(
            store
                .list_albums()
                .expect("list")
                .iter()
                .map(|album| album.name.as_str())
                .collect::<Vec<_>>(),
            ["Autumn", "Winter"]
        );

        store.rename_album("a1", "Spring").expect("rename");
        assert_eq!(store.list_albums().expect("list")[0].name, "Spring");

        assert!(store.delete_album("a1").expect("delete"));
        assert_eq!(store.list_albums().expect("list").len(), 1);
    }

    #[test]
    fn cover_can_be_set_replaced_and_cleared() {
        let store = Store::open_in_memory().expect("open store");
        store.create_album("a", "Album").expect("create");

        store
            .set_album_cover("a", Some("a.jpg"))
            .expect("set cover");
        assert_eq!(
            store.list_albums().expect("list")[0].cover_file_name.as_deref(),
            Some("a.jpg")
        );

        store
            .set_album_cover("a", Some("b.jpg"))
            .expect("replace cover");
        assert_eq!(
            store.list_albums().expect("list")[0].cover_file_name.as_deref(),
            Some("b.jpg")
        );

        store.set_album_cover("a", None).expect("clear cover");
        assert_eq!(store.list_albums().expect("list")[0].cover_file_name, None);
    }

    #[test]
    fn set_tracks_orders_and_replaces_membership() {
        let store = Store::open_in_memory().expect("open store");
        store
            .insert_tracks(&[track("a"), track("b"), track("c")])
            .expect("insert tracks");
        store.create_album("al", "Album").expect("create");

        store
            .set_album_tracks("al", &["c".to_string(), "a".to_string()])
            .expect("set tracks");
        assert_eq!(store.list_albums().expect("list")[0].track_ids, ["c", "a"]);

        store
            .set_album_tracks("al", &["b".to_string()])
            .expect("replace tracks");
        assert_eq!(store.list_albums().expect("list")[0].track_ids, ["b"]);

        store.set_album_tracks("al", &[]).expect("clear tracks");
        assert!(store.list_albums().expect("list")[0].track_ids.is_empty());
    }

    #[test]
    fn rejects_invalid_names_missing_albums_and_duplicates() {
        let store = Store::open_in_memory().expect("open store");

        assert!(matches!(
            store.create_album("a", "   "),
            Err(StoreError::InvalidAlbumName)
        ));
        assert!(matches!(
            store.rename_album("missing", "Name"),
            Err(StoreError::NotFound)
        ));
        assert!(matches!(
            store.set_album_cover("missing", Some("x.jpg")),
            Err(StoreError::NotFound)
        ));
        assert!(matches!(
            store.set_album_tracks("missing", &[]),
            Err(StoreError::NotFound)
        ));

        store.create_album("a", "Album").expect("create");
        assert!(matches!(
            store.rename_album("a", " "),
            Err(StoreError::InvalidAlbumName)
        ));
        assert!(matches!(
            store.set_album_tracks("a", &["x".to_string(), "x".to_string()]),
            Err(StoreError::DuplicateTrack)
        ));
        assert!(!store.delete_album("missing").expect("delete missing"));
    }

    #[test]
    fn deleting_a_track_removes_it_from_albums() {
        let store = Store::open_in_memory().expect("open store");
        store
            .insert_tracks(&[track("a"), track("b")])
            .expect("insert tracks");
        store.create_album("al", "Album").expect("create");
        store
            .set_album_tracks("al", &["a".to_string(), "b".to_string()])
            .expect("set tracks");

        store.delete_track("a").expect("delete track");

        assert_eq!(store.list_albums().expect("list")[0].track_ids, ["b"]);
    }
}

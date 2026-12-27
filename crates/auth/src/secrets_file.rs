//! Account secrets on macOS ([`SecretsFile`]): one file, `secrets.json`, in the profile's folder.
//! It replaces the Keychain, so a copy of the folder on another Mac has every sign-in.
//!
//! The secrets are not encrypted: the file is private to the user (mode 600), and any program
//! that runs as the user can read it. FileVault protects it on a computer that is off.

use std::collections::BTreeMap;
use std::fs::{self, File};
use std::io::{self, ErrorKind, Write};
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};

use hyperbox_core::contract::model::AccountId;
use hyperbox_core::contract::{BoxFuture, Error, Result};
use hyperbox_core::private_fs;
use serde::{Deserialize, Serialize};
use zeroize::Zeroizing;

use crate::secrets::{SecretKind, Secrets};

const FILE: &str = "secrets.json";
const VERSION: u32 = 1;

#[derive(Serialize, Deserialize)]
struct Content {
    v: u32,
    /// `<account id>/<kind>` to secret.
    secrets: BTreeMap<String, String>,
}

impl Default for Content {
    fn default() -> Self {
        Self {
            v: VERSION,
            secrets: BTreeMap::new(),
        }
    }
}

#[derive(Clone)]
pub struct SecretsFile {
    home: PathBuf,
}

impl SecretsFile {
    /// The file of this profile. It is made when the first secret is saved.
    pub async fn connect() -> Result<Self> {
        Ok(Self::in_home(hyperbox_core::profile::home()))
    }

    fn in_home(home: PathBuf) -> Self {
        Self { home }
    }

    /// The file, when there is one, can be read.
    pub async fn ready(&self) -> Result<()> {
        self.blocking(|file| file.read().map(drop)).await
    }

    fn path(&self) -> PathBuf {
        self.home.join(FILE)
    }

    async fn blocking<T: Send + 'static>(
        &self,
        work: impl FnOnce(&Self) -> Result<T> + Send + 'static,
    ) -> Result<T> {
        let file = self.clone();
        tokio::task::spawn_blocking(move || work(&file))
            .await
            .map_err(|e| Error::Storage(format!("the work on the secrets file ended: {e}")))?
    }

    fn read(&self) -> Result<Content> {
        let path = self.path();
        let bytes = match fs::read(&path) {
            Ok(bytes) => Zeroizing::new(bytes),
            Err(e) if e.kind() == ErrorKind::NotFound => return Ok(Content::default()),
            Err(e) => return Err(failed("read", &e)),
        };
        // A copy from another disk can lose the mode.
        keep_private(&path).map_err(|e| failed("made private", &e))?;
        // The parser's error can quote the file.
        let content: Content = serde_json::from_slice(&bytes)
            .map_err(|_| Error::Storage("the secrets file is not readable".into()))?;
        if content.v != VERSION {
            return Err(Error::Storage(
                "the secrets file is from another version of Hyperbox".into(),
            ));
        }
        Ok(content)
    }

    /// Reads, changes and replaces the file under a lock, so two writers never lose a secret. A
    /// file that does not read is never replaced.
    fn change(&self, edit: impl FnOnce(&mut BTreeMap<String, String>)) -> Result<()> {
        private_fs::dir_builder()
            .recursive(true)
            .create(&self.home)
            .map_err(|e| failed("saved", &e))?;
        let _lock = self.lock().map_err(|e| failed("locked", &e))?;
        let mut content = self.read()?;
        edit(&mut content.secrets);
        let bytes = serde_json::to_vec(&content)
            .map(Zeroizing::new)
            .map_err(|_| Error::Storage("the secrets could not be written as JSON".into()))?;
        self.replace(&bytes).map_err(|e| failed("saved", &e))
    }

    /// The lock is a file of its own: each save replaces `secrets.json`.
    fn lock(&self) -> io::Result<File> {
        let file = private_fs::file_options()
            .write(true)
            .create(true)
            .truncate(false)
            .open(self.home.join("secrets.lock"))?;
        loop {
            match file.lock() {
                Err(e) if e.kind() == ErrorKind::Interrupted => {}
                done => return done.map(|()| file),
            }
        }
    }

    /// Writes a new file, then renames it, so a cut leaves the old secrets or the new ones.
    fn replace(&self, bytes: &[u8]) -> io::Result<()> {
        let new = self.home.join("secrets.json.new");
        let mut out = private_fs::file_options()
            .write(true)
            .create(true)
            .truncate(true)
            .open(&new)?;
        keep_private(&new)?;
        out.write_all(bytes)?;
        out.sync_all()?;
        fs::rename(&new, self.path())
    }
}

fn keep_private(path: &Path) -> io::Result<()> {
    if private_fs::owner_only(&fs::metadata(path)?) {
        return Ok(());
    }
    fs::set_permissions(path, fs::Permissions::from_mode(0o600))
}

fn failed(what: &str, e: &io::Error) -> Error {
    Error::Storage(format!("the secrets file could not be {what}: {e}"))
}

fn key(account: AccountId, kind: SecretKind) -> String {
    format!("{}/{}", account.0, kind.name())
}

impl Secrets for SecretsFile {
    fn store<'a>(
        &'a self,
        account: AccountId,
        kind: SecretKind,
        secret: &'a str,
    ) -> BoxFuture<'a, Result<()>> {
        let secret = secret.to_owned();
        Box::pin(self.blocking(move |file| {
            file.change(|secrets| {
                secrets.insert(key(account, kind), secret);
            })
        }))
    }

    fn load(&self, account: AccountId, kind: SecretKind) -> BoxFuture<'_, Result<Option<String>>> {
        Box::pin(self.blocking(move |file| Ok(file.read()?.secrets.remove(&key(account, kind)))))
    }

    fn delete(&self, account: AccountId, kind: SecretKind) -> BoxFuture<'_, Result<()>> {
        Box::pin(self.blocking(move |file| {
            file.change(|secrets| {
                secrets.remove(&key(account, kind));
            })
        }))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const ANA: AccountId = AccountId(1);
    const ZOE: AccountId = AccountId(2);

    fn mode(path: &Path) -> u32 {
        fs::metadata(path).unwrap().permissions().mode() & 0o777
    }

    #[tokio::test]
    async fn a_copy_of_the_folder_has_the_secrets() {
        let dir = tempfile::tempdir().unwrap();
        let (old, new) = (dir.path().join("old"), dir.path().join("new"));
        let secrets = SecretsFile::in_home(old.clone());
        secrets.ready().await.unwrap();
        assert_eq!(secrets.load(ANA, SecretKind::Password).await.unwrap(), None);
        secrets
            .store(ANA, SecretKind::Password, "first")
            .await
            .unwrap();
        secrets
            .store(ANA, SecretKind::Password, "second")
            .await
            .unwrap();
        secrets
            .store(ZOE, SecretKind::RefreshToken, "token")
            .await
            .unwrap();

        fs::create_dir(&new).unwrap();
        fs::copy(old.join(FILE), new.join(FILE)).unwrap();
        let copy = SecretsFile::in_home(new);
        assert_eq!(
            copy.load(ANA, SecretKind::Password).await.unwrap(),
            Some("second".into())
        );
        assert_eq!(
            copy.load(ZOE, SecretKind::RefreshToken).await.unwrap(),
            Some("token".into())
        );
    }

    #[tokio::test]
    async fn a_deleted_secret_goes_and_the_others_stay() {
        let dir = tempfile::tempdir().unwrap();
        let secrets = SecretsFile::in_home(dir.path().into());
        secrets.delete(ANA, SecretKind::Password).await.unwrap();
        secrets
            .store(ANA, SecretKind::Password, "gone")
            .await
            .unwrap();
        secrets
            .store(ZOE, SecretKind::Password, "kept")
            .await
            .unwrap();
        secrets.delete(ANA, SecretKind::Password).await.unwrap();
        assert_eq!(secrets.load(ANA, SecretKind::Password).await.unwrap(), None);
        assert_eq!(
            secrets.load(ZOE, SecretKind::Password).await.unwrap(),
            Some("kept".into())
        );
    }

    #[tokio::test]
    async fn the_file_is_private_and_a_copy_becomes_private() {
        let dir = tempfile::tempdir().unwrap();
        let secrets = SecretsFile::in_home(dir.path().into());
        let path = dir.path().join(FILE);
        secrets.store(ANA, SecretKind::Password, "x").await.unwrap();
        assert_eq!(mode(&path), 0o600);
        fs::set_permissions(&path, fs::Permissions::from_mode(0o644)).unwrap();
        secrets.load(ANA, SecretKind::Password).await.unwrap();
        assert_eq!(mode(&path), 0o600);
    }

    #[tokio::test]
    async fn an_unreadable_file_is_an_error_and_is_never_replaced() {
        let dir = tempfile::tempdir().unwrap();
        let secrets = SecretsFile::in_home(dir.path().into());
        let path = dir.path().join(FILE);
        for bad in [
            "",
            "{\"v\":1,\"secr",
            r#"{"v":2,"secrets":{"1/password":"hidden"}}"#,
        ] {
            fs::write(&path, bad).unwrap();
            assert!(secrets.ready().await.is_err());
            assert!(secrets.load(ANA, SecretKind::Password).await.is_err());
            let error = secrets
                .store(ANA, SecretKind::Password, "x")
                .await
                .unwrap_err();
            assert!(!format!("{error:?}").contains("hidden"));
            assert_eq!(fs::read_to_string(&path).unwrap(), bad);
        }
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn writers_at_the_same_time_lose_nothing() {
        let dir = tempfile::tempdir().unwrap();
        let writers: Vec<_> = (1..=20)
            .map(|id| {
                let secrets = SecretsFile::in_home(dir.path().into());
                tokio::spawn(async move {
                    secrets
                        .store(AccountId(id), SecretKind::Password, "x")
                        .await
                        .unwrap();
                })
            })
            .collect();
        for writer in writers {
            writer.await.unwrap();
        }
        let saved = SecretsFile::in_home(dir.path().into()).read().unwrap();
        assert_eq!(saved.secrets.len(), 20);
    }
}

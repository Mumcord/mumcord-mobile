// SPDX-License-Identifier: AGPL-3.0-only

//! Identities: the certificates the user is known by on servers. The engine keeps the
//! certificate and its key in the app's secure storage; only label, common name, fingerprint,
//! date and default flag cross the bridge.

use mumcord_engine::Engine;

use crate::convert;
use crate::engine::{MumcordEngine, Saved};
use crate::error::BridgeError;
use crate::types::Identity;

/// Every identity, the default one first.
pub(crate) async fn list(engine: &Engine) -> Result<Vec<Identity>, BridgeError> {
    let identities = engine.identity_list().await?;
    Ok(identities.into_iter().map(convert::identity).collect())
}

/// The default identity; created from `name` when there is no identity at all.
pub(crate) async fn ensure_default(
    engine: &Engine,
    saved: &Saved,
    name: &str,
) -> Result<Identity, BridgeError> {
    let _gate = saved.gate.lock().await;
    if let Some(identity) = engine.identity().await? {
        return Ok(convert::identity(identity));
    }
    let created = engine.identity_create(name.to_owned(), None).await?;
    saved.refresh_identities(engine).await?;
    Ok(convert::identity(created))
}

#[uniffi::export]
impl MumcordEngine {
    /// Every identity, the default one first; also part of the snapshot. A change arrives as
    /// [`BridgeEvent::IdentitiesChanged`](crate::BridgeEvent::IdentitiesChanged).
    pub async fn identities(&self) -> Result<Vec<Identity>, BridgeError> {
        let engine = self.engine.clone();
        self.run(async move { list(&engine).await }).await
    }

    /// The default identity; when there is no identity at all, one is created with `name` as
    /// the name inside the certificate (the app's first start). Connecting still does the same
    /// silently with the server's user name, until both apps call this during their setup.
    pub async fn ensure_default_identity(&self, name: String) -> Result<Identity, BridgeError> {
        let (engine, saved) = (self.engine.clone(), self.saved.clone());
        self.run(async move { ensure_default(&engine, &saved, &name).await })
            .await
    }

    /// Creates a new identity (a self-signed certificate with the parameters of the desktop
    /// app) with `name` inside the certificate. `label` is the local label; `None` uses the
    /// name. The first identity becomes the default.
    pub async fn create_identity(
        &self,
        name: String,
        label: Option<String>,
    ) -> Result<Identity, BridgeError> {
        let (engine, saved) = (self.engine.clone(), self.saved.clone());
        self.run(async move {
            let _gate = saved.gate.lock().await;
            let created = engine.identity_create(name, label).await?;
            saved.refresh_identities(&engine).await?;
            Ok(convert::identity(created))
        })
        .await
    }

    /// Imports the bytes of a `.p12` / `.pfx` file as an additional identity. `password` is
    /// the file's password, empty for none. `label` is the local label; `None` uses the name
    /// inside the certificate. Fails with `DuplicateIdentity` when the certificate is already
    /// in the list, with `WrongPassword` for a wrong password and with `InvalidInput` for data
    /// that is no identity file.
    pub async fn import_identity(
        &self,
        data: Vec<u8>,
        password: String,
        label: Option<String>,
    ) -> Result<Identity, BridgeError> {
        let (engine, saved) = (self.engine.clone(), self.saved.clone());
        self.run(async move {
            let _gate = saved.gate.lock().await;
            let password = Some(password).filter(|password| !password.is_empty());
            let imported = engine.identity_import_bytes(data, password, label).await?;
            saved.refresh_identities(&engine).await?;
            Ok(convert::identity(imported))
        })
        .await
    }

    /// The identity as the bytes of a `.p12` file protected with `password`, for the system's
    /// share sheet. Fails with `InvalidInput` for an empty password.
    pub async fn export_identity(
        &self,
        identity_id: i64,
        password: String,
    ) -> Result<Vec<u8>, BridgeError> {
        let engine = self.engine.clone();
        self.run(async move { Ok(engine.identity_export_bytes(identity_id, password).await?) })
            .await
    }

    /// Makes an identity the default: servers that name no identity of their own connect with
    /// it from their next connection on.
    pub async fn set_default_identity(&self, identity_id: i64) -> Result<(), BridgeError> {
        let (engine, saved) = (self.engine.clone(), self.saved.clone());
        self.run(async move {
            let _gate = saved.gate.lock().await;
            engine.identity_set_default(identity_id).await?;
            saved.refresh_identities(&engine).await?;
            Ok(())
        })
        .await
    }

    /// Changes the local label of an identity; the certificate stays as it is.
    pub async fn rename_identity(
        &self,
        identity_id: i64,
        label: String,
    ) -> Result<Identity, BridgeError> {
        let (engine, saved) = (self.engine.clone(), self.saved.clone());
        self.run(async move {
            let _gate = saved.gate.lock().await;
            let renamed = engine.identity_rename(identity_id, label).await?;
            saved.refresh_identities(&engine).await?;
            Ok(convert::identity(renamed))
        })
        .await
    }

    /// Deletes an identity with its certificate and key. Servers that named it use the default
    /// identity again (the list arrives as `ServersChanged`); a connection made with it is
    /// ended first. Fails with `LastIdentity` for the only identity.
    pub async fn delete_identity(&self, identity_id: i64) -> Result<(), BridgeError> {
        let (engine, saved) = (self.engine.clone(), self.saved.clone());
        self.run(async move {
            let _gate = saved.gate.lock().await;
            let known = engine.identity_list().await?;
            if known.len() == 1 && known[0].id == identity_id {
                return Err(BridgeError::LastIdentity {
                    detail: "the last identity cannot be deleted".to_owned(),
                });
            }
            engine.identity_delete(identity_id).await?;
            saved.refresh_identities(&engine).await?;
            saved.refresh(&engine).await
        })
        .await
    }
}

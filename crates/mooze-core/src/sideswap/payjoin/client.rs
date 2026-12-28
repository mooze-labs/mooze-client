//! Client of SideSwap's `POST /payjoin`.
//!
//! The app calls SideSwap directly, as it does for swaps: no server of
//! ours stands in between. A refusal (HTTP 400) becomes [`Error::Http`]
//! with SideSwap's text. No call is retried: `start` opens an order, and
//! the caller starts again when one fails.

use lwk_wollet::elements::AssetId;

use super::api::{
    AcceptedAssetsRequest, ErrorBody, Request, Response, SignRequest, SignResponse, StartRequest, StartResponse,
};
use crate::domain::AppNetwork;
use crate::ports::{HttpClient, HttpMethod, HttpRequest, HttpResponse};
use crate::sideswap::protocol::USER_AGENT;
use crate::{Error, Result};

/// `POST /payjoin` on the Liquid mainnet.
pub const PAYJOIN_URL: &str = "https://api.sideswap.io/payjoin";

/// `POST /payjoin` on the Liquid testnet.
pub const PAYJOIN_TESTNET_URL: &str = "https://api-testnet.sideswap.io/payjoin";

/// Timeout of one call, as in SideSwap's own client.
pub const PAYJOIN_REQUEST_TIMEOUT_MS: u64 = 30_000;

/// The PayJoin route of `network`. None on regtest.
pub fn payjoin_url(network: AppNetwork) -> Option<&'static str> {
    match network {
        AppNetwork::Mainnet => Some(PAYJOIN_URL),
        AppNetwork::Testnet => Some(PAYJOIN_TESTNET_URL),
        AppNetwork::Regtest => None,
    }
}

/// Calls SideSwap's PayJoin route.
#[derive(Debug, Clone)]
pub struct PayjoinClient<H> {
    http: H,
    url: String,
    api_key: Option<String>,
}

impl<H: HttpClient> PayjoinClient<H> {
    /// Client of `url`. `api_key` is the SideSwap key of the app, if any.
    pub fn new(http: H, url: impl Into<String>, api_key: Option<String>) -> Self {
        Self { http, url: url.into(), api_key: api_key.filter(|k| !k.is_empty()) }
    }

    /// Client of the route of `network`. None on regtest.
    pub fn for_network(http: H, network: AppNetwork, api_key: Option<String>) -> Option<Self> {
        payjoin_url(network).map(|url| Self::new(http, url, api_key))
    }

    /// The assets SideSwap takes its fee in.
    pub async fn accepted_assets(&self) -> Result<Vec<AssetId>> {
        match reply(&self.call(&Request::AcceptedAssets(AcceptedAssetsRequest {})).await?)? {
            Response::AcceptedAssets(r) => Ok(r.accepted_asset.into_iter().map(|a| a.asset_id).collect()),
            _ => Err(Error::Protocol("payjoin: the reply is not the accepted assets".into())),
        }
    }

    /// Opens an order whose fee is paid in `asset`.
    pub async fn start(&self, asset: AssetId) -> Result<StartResponse> {
        let request =
            StartRequest { asset_id: asset, user_agent: USER_AGENT.to_owned(), api_key: self.api_key.clone() };
        match reply(&self.call(&Request::Start(request)).await?)? {
            Response::Start(r) => Ok(r),
            _ => Err(Error::Protocol("payjoin: the reply is not an order".into())),
        }
    }

    /// Sends the unsigned PSET of `order_id` (base64) and returns it with
    /// SideSwap's inputs signed.
    ///
    /// The request goes under `sign`, as SideSwap's own client sends it.
    /// The reply is read under `sign`, as that client reads it, and also
    /// bare (`{"pset": ...}`), as SideSwap's documentation prints it.
    pub async fn sign(&self, order_id: &str, pset: &str) -> Result<String> {
        let request = SignRequest { order_id: order_id.to_owned(), pset: pset.to_owned() };
        let body = self.call(&Request::Sign(request)).await?;
        match serde_json::from_slice::<Response>(&body) {
            Ok(Response::Sign(r)) => Ok(r.pset),
            Ok(_) => Err(Error::Protocol("payjoin: the reply is not a signed PSET".into())),
            Err(_) => reply::<SignResponse>(&body).map(|r| r.pset),
        }
    }

    /// The body of a 2xx reply to `request`.
    async fn call(&self, request: &Request) -> Result<Vec<u8>> {
        let request = HttpRequest::json(HttpMethod::Post, self.url.clone(), request)?
            .header("User-Agent", USER_AGENT)
            .timeout_ms(PAYJOIN_REQUEST_TIMEOUT_MS);
        success_body(self.http.send(request).await?)
    }
}

fn reply<T: serde::de::DeserializeOwned>(body: &[u8]) -> Result<T> {
    serde_json::from_slice(body).map_err(|e| Error::Protocol(format!("payjoin: unreadable reply: {e}")))
}

fn success_body(response: HttpResponse) -> Result<Vec<u8>> {
    if response.is_success() {
        return Ok(response.body);
    }
    let body = match serde_json::from_slice::<ErrorBody>(&response.body) {
        Ok(ErrorBody { error }) => error,
        Err(_) => String::from_utf8_lossy(&response.body).chars().take(200).collect(),
    };
    Err(Error::Http { status: response.status, body })
}

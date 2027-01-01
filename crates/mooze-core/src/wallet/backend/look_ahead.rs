//! The addresses a Liquid scan asks about next.
//!
//! LWK asks about 20 addresses in each round trip, and has no setting for
//! it: with 15,000 used addresses every scan takes 750 of them, more than a
//! minute on a phone. But it walks each chain from the start, so what it
//! asks next is known. [`LookAhead`] adds that to the request, and answers
//! LWK from what came with it.
//!
//! The scan is the same: LWK still decides where a chain ends. A scan of a
//! wallet that has scanned before asks about the same addresses as LWK
//! alone. A first scan may ask about some more, as it cannot tell where the
//! used ones end.

use std::collections::HashMap;
use std::sync::{Arc, Mutex, PoisonError};

use lwk_wollet::elements::Script;
use lwk_wollet::{Chain, History, Wollet, WolletDescriptor};

/// Addresses in one round trip, at most.
const SCRIPT_BATCH: u32 = 200;

/// Addresses LWK asks about at a time.
const LWK_BATCH: u32 = 20;

/// The scripts of the addresses of one wallet, each worked out once.
///
/// Every scan goes through all of them, and 15,000 take seconds of
/// processor. Clones share one list.
#[derive(Debug, Clone, Default)]
pub struct Scripts(Arc<Mutex<HashMap<Chain, Vec<Script>>>>);

impl Scripts {
    /// The script of the address `index` of `chain`. `None` when
    /// `descriptor` has no such address.
    fn get(&self, descriptor: &WolletDescriptor, chain: Chain, index: u32) -> Option<Script> {
        let index = usize::try_from(index).ok()?;
        let mut chains = self.0.lock().unwrap_or_else(PoisonError::into_inner);
        let scripts = chains.entry(chain).or_default();
        while scripts.len() <= index {
            let next = u32::try_from(scripts.len()).ok()?;
            scripts.push(descriptor.script_pubkey(chain, next).ok()?);
        }
        scripts.get(index).cloned()
    }

    /// How many are worked out.
    #[cfg(test)]
    pub(crate) fn len(&self) -> usize {
        self.0.lock().unwrap().values().map(Vec::len).sum()
    }
}

/// One chain of addresses.
struct Lane {
    chain: Chain,
    /// The first address nobody asked about yet.
    next: u32,
    /// LWK asks at least up to here: the used addresses, and the unused ones
    /// it looks at after them.
    known: u32,
    /// How many to ask about past `known`. It doubles each time, so a small
    /// wallet asks for little more than it needs.
    guess: u32,
}

impl Lane {
    fn new(chain: Chain, last_unused: u32) -> Self {
        let known = last_unused.div_ceil(LWK_BATCH).saturating_add(1).saturating_mul(LWK_BATCH);
        Self { chain, next: 0, known, guess: LWK_BATCH }
    }

    /// How many addresses the next request takes.
    fn take(&mut self) -> u32 {
        if self.next < self.known {
            return (self.known - self.next).min(SCRIPT_BATCH);
        }
        let guess = self.guess;
        self.guess = (guess * 2).min(SCRIPT_BATCH);
        guess
    }
}

/// What one scan asked about ahead of LWK. See the module.
pub(super) struct LookAhead {
    descriptor: WolletDescriptor,
    scripts: Scripts,
    lanes: [Lane; 2],
    answers: HashMap<Script, Vec<History>>,
}

impl LookAhead {
    /// For a scan of `wollet` as it is now, whose addresses are `scripts`.
    /// `None` for a wallet whose addresses cannot be worked out.
    pub(super) fn of(wollet: &Wollet, scripts: Scripts) -> Option<Self> {
        let external = wollet.address(None).ok()?.index();
        let internal = wollet.change(None).ok()?.index();
        let lanes = [Lane::new(Chain::External, external), Lane::new(Chain::Internal, internal)];
        Some(Self { descriptor: wollet.wollet_descriptor(), scripts, lanes, answers: HashMap::new() })
    }

    /// The histories of `scripts`, when an earlier request brought them all.
    pub(super) fn answer(&mut self, scripts: &[&Script]) -> Option<Vec<Vec<History>>> {
        if !scripts.iter().all(|script| self.answers.contains_key(*script)) {
            return None;
        }
        scripts.iter().map(|script| self.answers.remove(*script)).collect()
    }

    /// The scripts LWK asks about after `scripts`, to go in the same
    /// request. None when `scripts` are not the next of a chain.
    pub(super) fn after(&mut self, scripts: &[&Script]) -> Vec<Script> {
        let Ok(asked) = u32::try_from(scripts.len()) else { return vec![] };
        let (descriptor, all) = (&self.descriptor, &self.scripts);
        let is_next = |lane: &&mut Lane| {
            let next = all.get(descriptor, lane.chain, lane.next);
            next.is_some() && next.as_ref() == scripts.first().copied()
        };
        let Some(lane) = self.lanes.iter_mut().find(is_next) else { return vec![] };
        let (from, to) = (lane.next + asked, lane.next + lane.take().max(asked));
        lane.next = to;
        (from..to).map_while(|index| all.get(descriptor, lane.chain, index)).collect()
    }

    /// Keeps `histories`, which LWK did not ask for yet.
    pub(super) fn keep(&mut self, histories: impl IntoIterator<Item = (Script, Vec<History>)>) {
        self.answers.extend(histories);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::domain::AppNetwork;
    use crate::wallet::descriptors::liquid_descriptor;

    const ABANDON: &str =
        "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about";

    /// What the requests of a chain take, for LWK to get to `until`.
    fn requests(last_unused: u32, until: u32) -> Vec<u32> {
        let mut lane = Lane::new(Chain::External, last_unused);
        let mut taken = vec![];
        while lane.next < until {
            let take = lane.take();
            lane.next += take;
            taken.push(take);
        }
        taken
    }

    #[test]
    fn a_wallet_that_scanned_before_asks_only_what_lwk_would() {
        // LWK stops at 20 unused addresses in a row, from a multiple of 20.
        assert_eq!(requests(0, 20), [20]);
        assert_eq!(requests(1, 40), [40]);
        assert_eq!(requests(20, 40), [40]);
        assert_eq!(requests(21, 60), [60]);
        assert_eq!(requests(450, 480), [200, 200, 80]);
        assert_eq!(requests(15_000, 15_020).len(), 76);
    }

    #[test]
    fn each_script_is_worked_out_once() {
        let of = |phrase, network| liquid_descriptor(phrase, network).unwrap();
        let ours = of(ABANDON, AppNetwork::Testnet);
        let other = of(ABANDON, AppNetwork::Mainnet);
        let scripts = Scripts::default();
        for (chain, index) in [(Chain::External, 3), (Chain::Internal, 0), (Chain::External, 1)] {
            let script = ours.script_pubkey(chain, index).unwrap();
            assert_ne!(other.script_pubkey(chain, index).unwrap(), script);
            assert_eq!(scripts.get(&ours, chain, index).unwrap(), script);
            // From the list, whatever would work it out.
            assert_eq!(scripts.clone().get(&other, chain, index).unwrap(), script);
        }
    }

    #[test]
    fn a_first_scan_asks_for_more_each_time() {
        assert_eq!(requests(0, 700), [20, 20, 40, 80, 160, 200, 200]);
        assert_eq!(requests(0, 15_020).len(), 79);
    }
}

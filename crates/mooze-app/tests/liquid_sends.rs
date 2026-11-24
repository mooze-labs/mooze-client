//! The facade lists one Liquid send for hosts: the reviewed draft. The
//! mobile app holds its Liquid spend lock around that call only, so a send
//! that builds and signs in one call would sign outside the lock.
#![cfg(feature = "codegen")]

use mooze_app::methods::METHODS;

#[test]
fn the_only_listed_liquid_broadcast_signs_a_reviewed_draft() {
    let broadcasts: Vec<&str> = METHODS
        .iter()
        .filter(|m| m.name.starts_with("liquid_") && (m.returns)() == "BroadcastResultDto")
        .map(|m| m.name)
        .collect();

    assert_eq!(broadcasts, ["liquid_confirm_send"]);
}

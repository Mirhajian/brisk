use anyhow::{Context, Result, anyhow};
use matrix_sdk::RoomState;
use matrix_sdk::ruma::events::StateEventType;
use matrix_sdk::ruma::events::room::power_levels::{RoomPowerLevels, UserPowerLevel};
use matrix_sdk::ruma::{Int, OwnedRoomId, OwnedUserId, UserId};

use crate::engine;

use super::matrix_api::{RoomPermissionsDto, normalize_user_id};

const MAX_ROOM_AVATAR_BYTES: usize = 10 * 1024 * 1024;

pub(crate) fn validate_room_id(room_id: &str) -> Result<OwnedRoomId> {
    let trimmed = room_id.trim();
    if trimmed.is_empty() {
        return Err(anyhow!("Room ID cannot be empty"));
    }
    trimmed.parse::<OwnedRoomId>().context("Invalid Matrix room ID")
}

pub(crate) fn validate_target_user_id(raw: &str, server_name: &str) -> Result<OwnedUserId> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return Err(anyhow!("User ID cannot be empty"));
    }
    if trimmed.chars().any(char::is_whitespace) {
        return Err(anyhow!("Invalid Matrix user ID: whitespace is not allowed"));
    }
    if trimmed.starts_with('!') || trimmed.starts_with('#') || trimmed.starts_with('$') {
        return Err(anyhow!("Invalid Matrix user ID: must be a user ID, not a room or event ID"));
    }
    normalize_user_id(trimmed, server_name)
}

pub(crate) fn validate_room_name(name: &str) -> Result<String> {
    let trimmed = name.trim();
    if trimmed.is_empty() {
        return Err(anyhow!("Room name cannot be empty"));
    }
    Ok(trimmed.to_string())
}

pub(crate) fn validate_avatar_bytes(bytes: &[u8]) -> Result<()> {
    if bytes.is_empty() {
        return Err(anyhow!("Room avatar image cannot be empty"));
    }
    if bytes.len() > MAX_ROOM_AVATAR_BYTES {
        return Err(anyhow!("Room avatar image exceeds 10 MB limit"));
    }
    Ok(())
}

/// Builds a clean `https://matrix.to/#/...` invite link.
///
/// Prefers the room's canonical alias when present (e.g.
/// `https://matrix.to/#/#team:example.org`). Otherwise uses the room ID with a
/// `?via=<server_name>` routing hint (e.g.
/// `https://matrix.to/#/!abc123:example.org?via=example.org`).
pub(crate) fn build_room_invite_link(
    room_id: &str,
    canonical_alias: Option<&str>,
    via_server: Option<&str>,
) -> Result<String> {
    let parsed_room_id = validate_room_id(room_id)?;

    if let Some(alias) = canonical_alias.map(str::trim).filter(|s| !s.is_empty()) {
        if alias.starts_with('#') && alias.contains(':') && !alias.chars().any(char::is_whitespace)
        {
            return Ok(format!("https://matrix.to/#/{alias}"));
        }
    }

    let via = via_server
        .map(str::trim)
        .filter(|s| !s.is_empty() && !s.chars().any(char::is_whitespace))
        .or_else(|| parsed_room_id.server_name().map(|s| s.as_str()));

    match via {
        Some(server) => Ok(format!(
            "https://matrix.to/#/{}?via={}",
            parsed_room_id.as_str(),
            server
        )),
        None => Ok(format!("https://matrix.to/#/{}", parsed_room_id.as_str())),
    }
}

pub(crate) fn compute_room_permissions(
    is_invite: bool,
    power_levels: &RoomPowerLevels,
    user_id: &UserId,
) -> RoomPermissionsDto {
    let own_power_level: i64 = match power_levels.for_user(user_id) {
        UserPowerLevel::Infinite => 1000,
        UserPowerLevel::Int(i) => i.into(),
        _ => 0,
    };

    if is_invite {
        return RoomPermissionsDto {
            own_power_level,
            can_change_name: false,
            can_change_topic: false,
            can_change_avatar: false,
            can_invite: false,
            can_kick: false,
            can_ban: false,
            can_change_power_levels: false,
            can_redact_others: false,
            can_pin: false,
        };
    }

    RoomPermissionsDto {
        own_power_level,
        can_change_name: power_levels.user_can_send_state(user_id, StateEventType::RoomName),
        can_change_topic: power_levels.user_can_send_state(user_id, StateEventType::RoomTopic),
        can_change_avatar: power_levels.user_can_send_state(user_id, StateEventType::RoomAvatar),
        can_invite: power_levels.user_can_invite(user_id),
        can_kick: power_levels.user_can_kick(user_id),
        can_ban: power_levels.user_can_ban(user_id),
        can_change_power_levels: power_levels
            .user_can_send_state(user_id, StateEventType::RoomPowerLevels),
        can_redact_others: power_levels.user_can_redact_event_of_other(user_id),
        can_pin: power_levels.user_can_send_state(user_id, StateEventType::RoomPinnedEvents),
    }
}

pub(crate) async fn set_room_name(room_id: String, name: String) -> Result<()> {
    let rid = validate_room_id(&room_id)?;
    let clean_name = validate_room_name(&name)?;
    let (client, _) = engine::current_client()?;
    let room = client
        .get_room(&rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    room.set_name(clean_name)
        .await
        .context("failed to update room name")?;
    engine::mark_room_dirty(rid.as_str());
    Ok(())
}

pub(crate) async fn set_room_topic(room_id: String, topic: String) -> Result<()> {
    let rid = validate_room_id(&room_id)?;
    let (client, _) = engine::current_client()?;
    let room = client
        .get_room(&rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    room.set_room_topic(topic.trim())
        .await
        .context("failed to update room topic")?;
    engine::mark_room_dirty(rid.as_str());
    Ok(())
}

pub(crate) async fn set_room_avatar(
    room_id: String,
    bytes: Vec<u8>,
    mime_type: String,
) -> Result<()> {
    let rid = validate_room_id(&room_id)?;
    validate_avatar_bytes(&bytes)?;
    let (client, _) = engine::current_client()?;
    let room = client
        .get_room(&rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;

    let parsed_mime: mime::Mime = mime_type.trim().parse().unwrap_or(mime::IMAGE_PNG);
    let uploaded = client
        .media()
        .upload(&parsed_mime, bytes, None)
        .await
        .context("failed to upload room avatar")?;
    room.set_avatar_url(&uploaded.content_uri, None)
        .await
        .context("failed to update room avatar URL")?;
    engine::mark_room_dirty(rid.as_str());
    Ok(())
}

pub(crate) async fn invite_user_to_room(room_id: String, user_id: String) -> Result<()> {
    let rid = validate_room_id(&room_id)?;
    let (client, server_name) = engine::current_client()?;
    let target = validate_target_user_id(&user_id, &server_name)?;
    let room = client
        .get_room(&rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    room.invite_user_by_id(&target)
        .await
        .context("failed to invite user to room")?;
    engine::mark_room_dirty(rid.as_str());
    Ok(())
}

pub(crate) async fn kick_user_from_room(
    room_id: String,
    user_id: String,
    reason: Option<String>,
) -> Result<()> {
    let rid = validate_room_id(&room_id)?;
    let (client, server_name) = engine::current_client()?;
    let target = validate_target_user_id(&user_id, &server_name)?;
    let room = client
        .get_room(&rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    let clean_reason = reason
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty());
    room.kick_user(&target, clean_reason)
        .await
        .context("failed to kick user from room")?;
    engine::mark_room_dirty(rid.as_str());
    Ok(())
}

pub(crate) async fn ban_user_from_room(
    room_id: String,
    user_id: String,
    reason: Option<String>,
) -> Result<()> {
    let rid = validate_room_id(&room_id)?;
    let (client, server_name) = engine::current_client()?;
    let target = validate_target_user_id(&user_id, &server_name)?;
    let room = client
        .get_room(&rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    let clean_reason = reason
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty());
    room.ban_user(&target, clean_reason)
        .await
        .context("failed to ban user from room")?;
    engine::mark_room_dirty(rid.as_str());
    Ok(())
}

pub(crate) async fn set_member_power_level(
    room_id: String,
    user_id: String,
    power_level: i64,
) -> Result<()> {
    let rid = validate_room_id(&room_id)?;
    let level = Int::try_from(power_level).map_err(|_| anyhow!("Power level out of Matrix range"))?;
    let (client, server_name) = engine::current_client()?;
    let target = validate_target_user_id(&user_id, &server_name)?;
    let room = client
        .get_room(&rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    room.update_power_levels(vec![(target.as_ref(), level)])
        .await
        .context("failed to update member power level")?;
    engine::mark_room_dirty(rid.as_str());
    Ok(())
}

pub(crate) async fn get_room_invite_link(room_id: String) -> Result<String> {
    let rid = validate_room_id(&room_id)?;
    let (client, server_name) = engine::current_client()?;
    let room = client
        .get_room(&rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    let alias = room.canonical_alias().map(|a| a.to_string());
    let via = rid
        .server_name()
        .map(|s| s.as_str())
        .or_else(|| (!server_name.trim().is_empty()).then_some(server_name.as_str()));
    build_room_invite_link(rid.as_str(), alias.as_deref(), via)
}

pub(crate) async fn get_room_permissions(room_id: String) -> Result<RoomPermissionsDto> {
    let rid = validate_room_id(&room_id)?;
    let (client, _) = engine::current_client()?;
    let user_id = client
        .user_id()
        .ok_or_else(|| anyhow!("Matrix client is missing user_id"))?;
    let room = client
        .get_room(&rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    let is_invite = room.state() == RoomState::Invited;
    let power_levels = room
        .power_levels()
        .await
        .context("failed to load room power levels")?;
    Ok(compute_room_permissions(is_invite, &power_levels, user_id))
}

#[cfg(test)]
mod tests {
    use super::*;
    use matrix_sdk::ruma::events::TimelineEventType;
    use matrix_sdk::ruma::events::room::power_levels::{
        RoomPowerLevelsEventContent, RoomPowerLevelsSource,
    };
    use matrix_sdk::ruma::room_version_rules::AuthorizationRules;

    #[test]
    fn build_room_invite_link_prefers_canonical_alias_else_room_id_with_via() {
        let with_alias = build_room_invite_link(
            "!abc123:example.org",
            Some("#engineering:example.org"),
            Some("example.org"),
        )
        .unwrap();
        assert_eq!(with_alias, "https://matrix.to/#/#engineering:example.org");

        let without_alias =
            build_room_invite_link("!abc123:example.org", None, Some("matrix.example.org")).unwrap();
        assert_eq!(
            without_alias,
            "https://matrix.to/#/!abc123:example.org?via=matrix.example.org"
        );

        let fallback_room_server =
            build_room_invite_link("!abc123:example.org", None, None).unwrap();
        assert_eq!(
            fallback_room_server,
            "https://matrix.to/#/!abc123:example.org?via=example.org"
        );

        // Malformed alias falls back safely to room ID + via.
        let bad_alias = build_room_invite_link("!abc123:example.org", Some("not an alias"), None)
            .unwrap();
        assert_eq!(bad_alias, "https://matrix.to/#/!abc123:example.org?via=example.org");

        // Invalid or empty room IDs are rejected.
        assert!(build_room_invite_link("", None, None).is_err());
        assert!(build_room_invite_link("invalid-room", None, None).is_err());
    }

    #[test]
    fn compute_room_permissions_handles_admin_mod_member_invite_and_custom_thresholds() {
        let admin: OwnedUserId = "@admin:example.org".parse().unwrap();
        let mod_user: OwnedUserId = "@mod:example.org".parse().unwrap();
        let member: OwnedUserId = "@member:example.org".parse().unwrap();

        let mut content = RoomPowerLevelsEventContent::new(&AuthorizationRules::V11);
        content.users.insert(admin.clone(), Int::from(100));
        content.users.insert(mod_user.clone(), Int::from(50));
        content.users.insert(member.clone(), Int::from(0));
        content.invite = Int::from(50);
        content.kick = Int::from(50);
        content.ban = Int::from(50);
        content.redact = Int::from(50);
        content
            .events
            .insert(TimelineEventType::RoomPowerLevels, Int::from(100));

        let pl = RoomPowerLevels::new(
            RoomPowerLevelsSource::Original(content),
            &AuthorizationRules::V11,
            [admin.clone()],
        );

        let admin_perms = compute_room_permissions(false, &pl, &admin);
        assert_eq!(admin_perms.own_power_level, 100);
        assert!(admin_perms.can_change_name);
        assert!(admin_perms.can_change_topic);
        assert!(admin_perms.can_change_avatar);
        assert!(admin_perms.can_invite);
        assert!(admin_perms.can_kick);
        assert!(admin_perms.can_ban);
        assert!(admin_perms.can_change_power_levels);
        assert!(admin_perms.can_redact_others);
        assert!(admin_perms.can_pin);

        let mod_perms = compute_room_permissions(false, &pl, &mod_user);
        assert_eq!(mod_perms.own_power_level, 50);
        assert!(mod_perms.can_change_name);
        assert!(mod_perms.can_change_topic);
        assert!(mod_perms.can_change_avatar);
        assert!(mod_perms.can_invite);
        assert!(mod_perms.can_kick);
        assert!(mod_perms.can_ban);
        assert!(!mod_perms.can_change_power_levels);
        assert!(mod_perms.can_redact_others);
        assert!(mod_perms.can_pin);

        let member_perms = compute_room_permissions(false, &pl, &member);
        assert_eq!(member_perms.own_power_level, 0);
        assert!(!member_perms.can_change_name);
        assert!(!member_perms.can_change_topic);
        assert!(!member_perms.can_change_avatar);
        assert!(!member_perms.can_invite);
        assert!(!member_perms.can_kick);
        assert!(!member_perms.can_ban);
        assert!(!member_perms.can_change_power_levels);
        assert!(!member_perms.can_redact_others);
        assert!(!member_perms.can_pin);

        // Invited rooms must always return false for all mutating permissions.
        let invite_perms = compute_room_permissions(true, &pl, &admin);
        assert!(!invite_perms.can_change_name);
        assert!(!invite_perms.can_kick);
        assert!(!invite_perms.can_ban);
        assert!(!invite_perms.can_change_power_levels);
    }

    #[test]
    fn group_admin_input_validation_rejects_empty_and_malformed_ids() {
        assert!(validate_room_id("").is_err());
        assert!(validate_room_id("   ").is_err());
        assert!(validate_room_id("#alias:example.org").is_err());
        assert!(validate_room_id("!valid:example.org").is_ok());

        assert!(validate_target_user_id("", "example.org").is_err());
        assert!(validate_target_user_id("   ", "example.org").is_err());
        assert!(validate_target_user_id("alice bob", "example.org").is_err());
        assert!(validate_target_user_id("!room:example.org", "example.org").is_err());
        assert!(validate_target_user_id("#alias:example.org", "example.org").is_err());
        assert_eq!(
            validate_target_user_id("sara", "example.org").unwrap().as_str(),
            "@sara:example.org"
        );
        assert_eq!(
            validate_target_user_id("@sara:matrix.org", "example.org")
                .unwrap()
                .as_str(),
            "@sara:matrix.org"
        );

        assert!(validate_room_name("").is_err());
        assert!(validate_room_name("   ").is_err());
        assert_eq!(validate_room_name("  Team  ").unwrap(), "Team");

        assert!(validate_avatar_bytes(&[]).is_err());
        assert!(validate_avatar_bytes(&[1, 2, 3]).is_ok());
    }
}

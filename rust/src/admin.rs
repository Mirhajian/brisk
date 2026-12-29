/// Pure helper functions for Conduit admin room detection and formatting.
pub fn is_admin_room(
    display_name: &str,
    canonical_alias: Option<&str>,
    server_name: &str,
    member_ids: &[String],
) -> bool {
    let target_bot = format!("@conduit:{server_name}").to_lowercase();
    if member_ids.iter().any(|m| m.to_lowercase() == target_bot) {
        return true;
    }
    if member_ids
        .iter()
        .any(|m| m.to_lowercase().starts_with("@conduit:"))
    {
        return true;
    }
    let name_lower = display_name.to_lowercase();
    let alias_lower = canonical_alias.unwrap_or_default().to_lowercase();
    name_lower.contains("conduit admin")
        || name_lower.contains("admin room")
        || alias_lower.starts_with("#admins:")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn detects_admin_room_by_bot_member() {
        let members = vec![
            "@alice:example.org".to_string(),
            "@conduit:example.org".to_string(),
        ];
        assert!(is_admin_room("Ops", None, "example.org", &members));
    }

    #[test]
    fn detects_admin_room_by_name_or_alias() {
        assert!(is_admin_room("Conduit Admin", None, "example.org", &[]));
        assert!(is_admin_room(
            "Staff",
            Some("#admins:example.org"),
            "example.org",
            &[]
        ));
    }

    #[test]
    fn does_not_flag_regular_dm() {
        let members = vec!["@alice:example.org".to_string(), "@bob:example.org".to_string()];
        assert!(!is_admin_room("Bob", None, "example.org", &members));
    }
}

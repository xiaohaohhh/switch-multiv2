// SPDX-License-Identifier: AGPL-3.0-only

use std::fs::{self, OpenOptions};
use std::io::{self, ErrorKind};
use std::path::{Path, PathBuf};

fn marker(state_dir: &Path, thread_id: &str) -> io::Result<PathBuf> {
    if thread_id.len() != 36
        || !thread_id.bytes().enumerate().all(|(index, byte)| {
            if matches!(index, 8 | 13 | 18 | 23) {
                byte == b'-'
            } else {
                byte.is_ascii_hexdigit()
            }
        })
    {
        return Err(io::Error::new(ErrorKind::InvalidInput, "invalid thread id"));
    }
    Ok(state_dir
        .join("portable-mode-v1")
        .join(thread_id.to_ascii_lowercase()))
}

pub fn is_portable(state_dir: &Path, thread_id: &str) -> io::Result<bool> {
    match fs::symlink_metadata(marker(state_dir, thread_id)?) {
        Ok(metadata) => Ok(metadata.is_file() && metadata.len() == 0),
        Err(error) if error.kind() == ErrorKind::NotFound => Ok(false),
        Err(error) => Err(error),
    }
}

pub fn mark_portable(state_dir: &Path, thread_id: &str) -> io::Result<()> {
    let marker_path = marker(state_dir, thread_id)?;
    fs::create_dir_all(state_dir.join("portable-mode-v1"))?;
    match OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(marker_path)
    {
        Ok(file) => file.sync_all(),
        Err(error)
            if error.kind() == ErrorKind::AlreadyExists && is_portable(state_dir, thread_id)? =>
        {
            Ok(())
        }
        Err(error) => Err(error),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn portable_marker_is_readable_by_a_new_process() {
        const STATE_ENV: &str = "SWITCH_MULTIV2_PORTABLE_MODE_TEST_STATE";
        const THREAD: &str = "019a0000-0000-7000-8000-000000000003";
        if let Some(state) = std::env::var_os(STATE_ENV) {
            assert!(is_portable(Path::new(&state), THREAD).unwrap());
            return;
        }

        let state = tempfile::tempdir().unwrap();
        mark_portable(state.path(), THREAD).unwrap();
        let test_name = concat!(
            module_path!(),
            "::portable_marker_is_readable_by_a_new_process"
        );
        let test_name = test_name.split_once("::").unwrap().1;
        let output = std::process::Command::new(std::env::current_exe().unwrap())
            .args(["--exact", test_name])
            .env(STATE_ENV, state.path())
            .output()
            .unwrap();
        assert!(output.status.success(), "{output:?}");
        assert!(String::from_utf8_lossy(&output.stdout).contains("1 passed"));
    }

    #[test]
    fn marking_a_child_persists_without_marking_its_parent() {
        let state = tempfile::tempdir().unwrap();
        let child = "019A0000-0000-7000-8000-000000000001";
        let parent = "019a0000-0000-7000-8000-000000000002";
        let rollout = state.path().join("rollout.jsonl");
        std::fs::write(&rollout, b"original history\n").unwrap();
        assert!(!is_portable(state.path(), child).unwrap());

        mark_portable(state.path(), child).unwrap();
        mark_portable(state.path(), child).unwrap();
        assert!(is_portable(state.path(), &child.to_ascii_lowercase()).unwrap());
        assert!(!is_portable(state.path(), parent).unwrap());
        assert_eq!(std::fs::read(rollout).unwrap(), b"original history\n");
    }

    #[test]
    fn unknown_thread_identity_does_not_create_state() {
        let state = tempfile::tempdir().unwrap();
        for invalid in ["", "../rollout.jsonl", "parent-thread", "sk-not-a-thread"] {
            assert!(mark_portable(state.path(), invalid).is_err());
            assert!(is_portable(state.path(), invalid).is_err());
        }
        assert_eq!(std::fs::read_dir(state.path()).unwrap().count(), 0);
    }
}

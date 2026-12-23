use std::fs;

use serde_json::json;

use crate::Result;

/// Pages that n processes share count 1/n for each, so the sum is what the whole group costs.
pub fn print() -> Result<()> {
    let me = std::process::id();
    let (mut processes, mut anon, mut file) = (0, 0, 0);
    for entry in fs::read_dir("/proc")? {
        let Ok(pid) = entry?.file_name().to_string_lossy().parse::<u32>() else { continue };
        // Pid 1 is docker's init.
        if pid == 1 || pid == me {
            continue;
        }
        let Ok(rollup) = fs::read_to_string(format!("/proc/{pid}/smaps_rollup")) else { continue };
        let kb = |field: &str| -> u64 {
            let line = rollup.lines().find(|line| line.starts_with(field));
            line.and_then(|line| line.split_whitespace().nth(1)?.parse().ok()).unwrap_or(0)
        };
        processes += 1;
        anon += kb("Pss_Anon:");
        file += kb("Pss_File:") + kb("Pss_Shmem:");
    }
    println!("{}", json!({ "processes": processes, "anonKb": anon, "fileKb": file }));
    Ok(())
}

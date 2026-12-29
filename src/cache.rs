//! What clang made, kept for the next build: `~/.cache/zeus` has each file under
//! a name that stands for all it depends on. So nothing in it is ever out of
//! date, and it can be deleted at any time.

use std::fs::{self, File};
use std::hash::{DefaultHasher, Hash, Hasher};
use std::path::{Path, PathBuf};
use std::time::{Duration, SystemTime};

const DAY: Duration = Duration::from_secs(24 * 60 * 60);
/// A file that no build has used for this long goes away.
const UNUSED: Duration = Duration::from_secs(7 * 24 * 60 * 60);
/// The oldest ones go too when there is more than this.
const ROOM: u64 = 2 << 30;

pub struct Cache {
    folder: PathBuf,
    /// All that every file depends on.
    base: [DefaultHasher; 2],
}

impl Cache {
    /// `None` without a folder for it, or without clang. The `sources` are part
    /// of what everything depends on, like this clang.
    pub fn open(sources: impl Hash) -> Option<Cache> {
        let name = if cfg!(windows) { "clang.exe" } else { "clang" };
        let clang = std::env::split_paths(&std::env::var_os("PATH")?).map(|d| d.join(name)).find(|p| p.is_file())?;
        let clang = clang.canonicalize().ok()?;
        let about = fs::metadata(&clang).ok()?;
        // What changes the work of clang on a Mac.
        let system = ["SDKROOT", "MACOSX_DEPLOYMENT_TARGET"].map(std::env::var_os);
        let base = [0u8, 1].map(|n| {
            let mut h = DefaultHasher::new();
            (n, std::env::consts::ARCH, &sources, &clang, about.len(), about.modified().ok(), &system).hash(&mut h);
            h
        });
        let absolute = |name| std::env::var_os(name).map(PathBuf::from).filter(|p| p.is_absolute());
        let folder = absolute("XDG_CACHE_HOME")
            .or_else(|| absolute("LOCALAPPDATA").filter(|_| cfg!(windows)))
            .or_else(|| Some(absolute("HOME")?.join(".cache")))?;
        Some(Cache { folder: folder.join("zeus"), base })
    }

    /// The path of what is made from `from`. 128 bits: two never are the same.
    pub fn path(&self, from: impl Hash) -> PathBuf {
        let [a, b] = self.base.clone().map(|mut h| {
            from.hash(&mut h);
            h.finish()
        });
        self.folder.join(format!("{a:016x}{b:016x}"))
    }

    /// Is it there? It then stays for some time more.
    pub fn has(&self, path: &Path) -> bool {
        let Ok(about) = fs::metadata(path) else { return false };
        if about.modified().is_ok_and(|t| t.elapsed().is_ok_and(|a| a > DAY)) {
            // Windows wants the right to write to change the date, and does not
            // give it for a program that runs.
            let _ =
                File::options().read(true).write(cfg!(windows)).open(path).map(|f| f.set_modified(SystemTime::now()));
        }
        true
    }

    /// Only saves time, so a failure is not one of the build. The file appears
    /// in one move: another compiler never reads half of it.
    pub fn keep(&self, made: &Path, path: &Path) {
        let part = path.with_extension(format!("{}.tmp", std::process::id()));
        let copied = fs::create_dir_all(&self.folder).is_ok() && fs::copy(made, &part).is_ok();
        if !copied || fs::rename(&part, path).is_err() {
            let _ = fs::remove_file(&part);
        }
    }

    /// Once a day, removes what is not used any more.
    pub fn clean(&self) {
        let mark = self.folder.join("cleaned");
        let recent = |t: SystemTime| t.elapsed().is_ok_and(|a| a < DAY);
        if fs::metadata(&mark).and_then(|m| m.modified()).is_ok_and(recent) || fs::write(&mark, "").is_err() {
            return;
        }
        let Ok(entries) = fs::read_dir(&self.folder) else { return };
        let mut all: Vec<(Duration, u64, PathBuf)> = entries
            .flatten()
            .filter_map(|e| {
                let about = e.metadata().ok().filter(|m| m.is_file())?;
                Some((about.modified().ok()?.elapsed().unwrap_or_default(), about.len(), e.path()))
            })
            .collect();
        all.sort();
        let mut size = 0;
        for (age, len, path) in all {
            size += len;
            if age > UNUSED || size > ROOM {
                let _ = fs::remove_file(path);
            }
        }
    }
}

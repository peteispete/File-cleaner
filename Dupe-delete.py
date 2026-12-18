import os
import re
import subprocess
import sys
import time
from datetime import datetime
from pathlib import Path
import tkinter as tk
from tkinter import ttk, messagebox

from send2trash import send2trash

try:
    from PIL import Image, ImageTk
    HAS_PIL = True
except ImportError:
    HAS_PIL = False

FOLDERS = [
    Path.home() / "Downloads",
    Path.home() / "Pictures",
    Path.home() / "Videos",
]

DOWNLOADS_FOLDER = Path.home() / "Downloads"
ONE_DAY_SECONDS = 24 * 60 * 60

# Excluded file extensions (matched case-insensitively)
EXCLUDED_EXTS = {".mkv"}

# Blacklisted apps/tools/projects (matched case-insensitively against filename or full path)
BLACKLIST_KEYWORDS = {
    "gt auto clicker",
    "autoclicker",
    "auto clicker",
    "steam",
    "bambu studio",
    "bambu",
    "3mf",
    "hackatime",
    "hack club",
    "wakatime",
    "tor",
    "aircrack",
    "basketball",
    "riko_project",
    "gpt-sovits",
}

# Stems/names that should automatically keep both files without UI review
AUTO_KEEP_STEMS = {
    "readme",
    "license",
    "licence",
    "authors",
    "author",
    "contributors",
    "credits",
}

IMAGE_EXTS = {".jpg", ".jpeg", ".png", ".gif", ".bmp", ".webp"}
TEXT_EXTS = {".txt", ".md", ".csv", ".py", ".json", ".log"}

COPY_SUFFIX_RE = re.compile(r"(?:\s*\([^()]+\))+$")
SINGLE_PAREN_RE = re.compile(r"\s*\([^()]+\)")
BASKETBALL_V_RE = re.compile(r"\bbasketball\s*v\b", re.IGNORECASE)

# Black & purple palette
BG_DARK = "#0c0914"
BG_PANEL = "#161024"
BG_ELEVATED = "#221738"
PURPLE_ACCENT = "#7c3aed"
PURPLE_BRIGHT = "#9f67ff"
PURPLE_DARK = "#4c1d95"
FG_TEXT = "#f3e8ff"
FG_MUTED = "#b794f4"


def is_excluded_ext(path: Path) -> bool:
    return path.suffix.lower() in EXCLUDED_EXTS


def is_excluded_dirname(dirname: str) -> bool:
    low = dirname.lower()
    return (
        "aircracker" in low
        or "aircrack" in low
        or "basketball" in low
        or "riko_project" in low
        or "gpt-sovits" in low
        or "tor" in low
        or bool(BASKETBALL_V_RE.search(dirname))
    )


def is_in_excluded_folder(path: Path) -> bool:
    """True if any parent folder name matches blacklisted project/app folders."""
    return any(is_excluded_dirname(part) for part in path.resolve().parent.parts)


def is_blacklisted(path: Path) -> bool:
    if is_excluded_ext(path) or is_in_excluded_folder(path):
        return True
    haystack = f"{path.name} {path}".lower()
    return any(kw in haystack for kw in BLACKLIST_KEYWORDS)


def is_auto_keep_doc(path: Path) -> bool:
    base = normalize_stem(path.stem)
    return base in AUTO_KEEP_STEMS or any(base.startswith(f"{k}_") or base.startswith(f"{k}-") for k in AUTO_KEEP_STEMS)


def is_photo_file(path: Path) -> bool:
    return path.suffix.lower() in IMAGE_EXTS


def count_copy_suffixes(path: Path) -> int:
    return len(SINGLE_PAREN_RE.findall(path.stem))


def normalize_stem(stem: str) -> str:
    cleaned = COPY_SUFFIX_RE.sub("", stem).strip()
    return (cleaned or stem).lower()


def path_depth(path: Path) -> int:
    return len(path.resolve().parts)


def is_nested_in_downloads(path: Path, downloads_dir: Path) -> bool:
    try:
        rel_parts = path.resolve().relative_to(downloads_dir.resolve()).parts
        return len(rel_parts) > 1
    except ValueError:
        return True


def has_setup_keyword(path: Path) -> bool:
    return "setup" in f"{path.name} {path}".lower()


def move_to_bin(path: Path) -> None:
    send2trash(str(path.resolve()))


def auto_bin_old_downloads_exe(downloads_dir: Path) -> int:
    """Sends non-blacklisted .exe files in Downloads older than 1 day to the bin if:
    - Not nested (directly in Downloads), OR
    - Nested inside a subfolder and contains 'setup'.
    """
    if not downloads_dir.exists():
        return 0

    cutoff = time.time() - ONE_DAY_SECONDS
    trashed = 0

    for root, dirnames, filenames in os.walk(downloads_dir):
        dirnames[:] = [d for d in dirnames if not is_excluded_dirname(d)]

        for name in filenames:
            path = Path(root) / name
            if not path.is_file() or path.suffix.lower() != ".exe":
                continue
            if is_blacklisted(path):
                continue
            try:
                if path.stat().st_mtime >= cutoff:
                    continue
                nested = is_nested_in_downloads(path, downloads_dir)
                if not nested or has_setup_keyword(path):
                    move_to_bin(path)
                    trashed += 1
                    reason = "NESTED SETUP .EXE" if nested else "TOP-LEVEL .EXE"
                    print(f"[SENT TO BIN - {reason}] {path}")
            except Exception as exc:
                print(f"[ERROR] Could not bin .exe {path}: {exc}")

    return trashed


def collect_duplicate_pairs(folders):
    grouped = {}
    skipped_blacklisted = 0
    scanned_files = 0

    for folder in folders:
        if not folder.exists():
            continue
        for root, dirnames, filenames in os.walk(folder):
            dirnames[:] = [d for d in dirnames if not is_excluded_dirname(d)]

            for name in filenames:
                path = Path(root) / name
                if not path.is_file():
                    continue

                scanned_files += 1
                if scanned_files % 1000 == 0:
                    print(f"Scanned {scanned_files} files...")

                if is_blacklisted(path):
                    skipped_blacklisted += 1
                    continue
                key = (normalize_stem(path.stem), path.suffix.lower())
                grouped.setdefault(key, []).append(path)

    print(f"Finished scanning {scanned_files} files.")
    if skipped_blacklisted:
        print(f"Skipped {skipped_blacklisted} blacklisted/excluded file(s).")

    pairs = []
    for matches in grouped.values():
        if len(matches) < 2:
            continue
        matches.sort(key=lambda p: p.stat().st_mtime, reverse=True)
        base = matches[0]
        for other in matches[1:]:
            pairs.append((base, other))
    return pairs


def auto_prune_pairs(pairs):
    """Auto-keeps both if either file is a README, LICENSE, or AUTHORS doc; otherwise
    auto-sends to Recycle Bin/Trash:
    0) Both files when both have copy suffixes and at least one is a clone-of-a-clone (2+ '(...)').
    1) A clone with '(...)' when paired with a clean file that has no '(...)'.
    2) The higher (less deep) file ONLY when path depths differ AND the file is a photo type.
    Keeps remaining pairs for the UI.
    """
    remaining_for_ui = []
    trashed_count = 0
    kept_both_docs = 0

    for left, right in pairs:
        if not left.exists() or not right.exists():
            continue

        if is_auto_keep_doc(left) or is_auto_keep_doc(right):
            kept_both_docs += 1
            print(f"[AUTO-KEPT BOTH - DOC] {left} | {right}")
            continue

        left_suffix_count = count_copy_suffixes(left)
        right_suffix_count = count_copy_suffixes(right)

        if left_suffix_count >= 1 and right_suffix_count >= 1 and max(left_suffix_count, right_suffix_count) >= 2:
            try:
                move_to_bin(left)
                trashed_count += 1
                print(f"[SENT TO BIN - CLONE OF CLONE] {left}")
            except Exception as exc:
                print(f"[ERROR] Could not send {left} to bin: {exc}")

            try:
                move_to_bin(right)
                trashed_count += 1
                print(f"[SENT TO BIN - CLONE OF CLONE] {right}")
            except Exception as exc:
                print(f"[ERROR] Could not send {right} to bin: {exc}")
            continue

        left_clone = left_suffix_count >= 1
        right_clone = right_suffix_count >= 1

        if left_clone != right_clone:
            clone_file, clean_file = (left, right) if left_clone else (right, left)
            try:
                move_to_bin(clone_file)
                trashed_count += 1
                print(f"[SENT TO BIN - CLONE] {clone_file} | Kept clean: {clean_file}")
                continue
            except Exception as exc:
                print(f"[ERROR] Could not send {clone_file} to bin: {exc}")

        left_depth = path_depth(left)
        right_depth = path_depth(right)

        if left_depth > right_depth and is_photo_file(right):
            try:
                move_to_bin(right)
                trashed_count += 1
                print(f"[SENT TO BIN - HIGHER PHOTO] {right} (depth {right_depth}) | Kept deeper: {left} (depth {left_depth})")
                continue
            except Exception as exc:
                print(f"[ERROR] Could not send {right} to bin: {exc}")
        elif right_depth > left_depth and is_photo_file(left):
            try:
                move_to_bin(left)
                trashed_count += 1
                print(f"[SENT TO BIN - HIGHER PHOTO] {left} (depth {left_depth}) | Kept deeper: {right} (depth {right_depth})")
                continue
            except Exception as exc:
                print(f"[ERROR] Could not send {left} to bin: {exc}")

        remaining_for_ui.append((left, right))

    if kept_both_docs:
        print(f"Auto-kept both files for {kept_both_docs} README/license/author pair(s).")

    return remaining_for_ui, trashed_count


def format_size(num_bytes):
    for unit in ("B", "KB", "MB", "GB"):
        if num_bytes < 1024:
            return f"{num_bytes:.1f} {unit}"
        num_bytes /= 1024
    return f"{num_bytes:.1f} TB"


def open_file_externally(path):
    try:
        if sys.platform == "win32":
            os.startfile(path)
        elif sys.platform == "darwin":
            subprocess.run(["open", str(path)], check=False)
        else:
            subprocess.run(["xdg-open", str(path)], check=False)
    except Exception as exc:
        messagebox.showerror("Error", f"Could not open file:\n{exc}")


class DuplicateReviewer(tk.Tk):
    def __init__(self, pairs):
        super().__init__()
        self.title("Duplicate File Reviewer")
        self.geometry("860x560")
        self.configure(bg=BG_DARK)
        self.pairs = pairs
        self.index = 0
        self.photo_refs = []

        self._setup_styles()

        self.header = ttk.Label(self, text="", style="Header.TLabel")
        self.header.pack(pady=(12, 4))

        self.depth_banner = ttk.Label(self, text="", style="Depth.TLabel")
        self.depth_banner.pack(pady=(0, 8))

        self.panes = ttk.Frame(self, style="Dark.TFrame")
        self.panes.pack(fill=tk.BOTH, expand=True, padx=12, pady=6)

        self.left_frame = self._build_side_panel(self.panes, "Left File")
        self.left_frame["frame"].pack(side=tk.LEFT, fill=tk.BOTH, expand=True, padx=6)

        self.right_frame = self._build_side_panel(self.panes, "Right File")
        self.right_frame["frame"].pack(side=tk.RIGHT, fill=tk.BOTH, expand=True, padx=6)

        self.actions = ttk.Frame(self, style="Dark.TFrame")
        self.actions.pack(pady=12)

        ttk.Button(
            self.actions,
            text="Bin Left (Keep Right)",
            style="Purple.TButton",
            command=lambda: self.delete_one(0),
        ).pack(side=tk.LEFT, padx=6)
        ttk.Button(
            self.actions,
            text="Keep Both / Skip",
            style="Dark.TButton",
            command=self.skip_pair,
        ).pack(side=tk.LEFT, padx=6)
        ttk.Button(
            self.actions,
            text="Bin Right (Keep Left)",
            style="Purple.TButton",
            command=lambda: self.delete_one(1),
        ).pack(side=tk.LEFT, padx=6)

        self.load_current_pair()

    def _setup_styles(self):
        style = ttk.Style(self)
        style.theme_use("clam")

        style.configure("Dark.TFrame", background=BG_DARK)
        style.configure("Panel.TLabelframe", background=BG_PANEL, bordercolor=PURPLE_ACCENT, relief="solid")
        style.configure(
            "Panel.TLabelframe.Label",
            background=BG_PANEL,
            foreground=PURPLE_BRIGHT,
            font=("Arial", 10, "bold"),
        )
        style.configure("Header.TLabel", background=BG_DARK, foreground=FG_TEXT, font=("Arial", 13, "bold"))
        style.configure("Depth.TLabel", background=BG_DARK, foreground=FG_MUTED, font=("Arial", 10, "bold"))
        style.configure("Info.TLabel", background=BG_PANEL, foreground=FG_TEXT, font=("Arial", 9))

        style.configure(
            "Purple.TButton",
            background=PURPLE_ACCENT,
            foreground=FG_TEXT,
            borderwidth=1,
            focusthickness=3,
            focuscolor=PURPLE_BRIGHT,
            padding=(10, 6),
        )
        style.map(
            "Purple.TButton",
            background=[("active", PURPLE_BRIGHT), ("pressed", PURPLE_DARK)],
            foreground=[("active", "#ffffff")],
        )

        style.configure(
            "Dark.TButton",
            background=BG_ELEVATED,
            foreground=FG_TEXT,
            bordercolor=PURPLE_ACCENT,
            padding=(10, 6),
        )
        style.map(
            "Dark.TButton",
            background=[("active", PURPLE_DARK), ("pressed", BG_PANEL)],
            foreground=[("active", "#ffffff")],
        )

    def _build_side_panel(self, parent, title):
        frame = ttk.LabelFrame(parent, text=title, style="Panel.TLabelframe", padding=10)
        info = ttk.Label(frame, text="", style="Info.TLabel", wraplength=370, justify=tk.LEFT)
        info.pack(anchor="w", pady=(0, 8))

        preview = tk.Label(
            frame,
            text="No preview",
            bg=BG_DARK,
            fg=FG_MUTED,
            highlightbackground=PURPLE_DARK,
            highlightthickness=1,
            width=42,
            height=13,
        )
        preview.pack(fill=tk.BOTH, expand=True, pady=(0, 8))

        open_btn = ttk.Button(frame, text="Open Externally", style="Dark.TButton")
        open_btn.pack()

        return {"frame": frame, "info": info, "preview": preview, "open_btn": open_btn}

    def _populate_panel(self, panel, path, depth):
        stat = path.stat()
        mtime = datetime.fromtimestamp(stat.st_mtime).strftime("%Y-%m-%d %H:%M:%S")
        panel["info"].config(
            text=(
                f"File: {path.name}\n"
                f"Path: {path}\n"
                f"Depth: {depth} levels | Size: {format_size(stat.st_size)}\n"
                f"Modified: {mtime}"
            )
        )
        panel["open_btn"].config(command=lambda p=path: open_file_externally(p))

        ext = path.suffix.lower()
        panel["preview"].config(image="", text="")

        if ext in IMAGE_EXTS and HAS_PIL:
            try:
                img = Image.open(path)
                img.thumbnail((320, 210))
                tk_img = ImageTk.PhotoImage(img)
                self.photo_refs.append(tk_img)
                panel["preview"].config(image=tk_img, text="")
                return
            except Exception:
                pass
        elif ext in TEXT_EXTS:
            try:
                snippet = path.read_text(errors="replace")[:500]
                panel["preview"].config(
                    text=snippet or "(empty file)", justify=tk.LEFT, anchor="nw"
                )
                return
            except Exception:
                pass

        panel["preview"].config(
            text=f"No inline preview for {ext or 'file'}\nClick 'Open Externally' to view."
        )

    def load_current_pair(self):
        self.photo_refs.clear()

        while self.index < len(self.pairs):
            left, right = self.pairs[self.index]
            if left.exists() and right.exists():
                break
            self.index += 1

        if self.index >= len(self.pairs):
            messagebox.showinfo("Done", "All remaining duplicate pairs have been reviewed!")
            self.destroy()
            return

        left, right = self.pairs[self.index]
        left_depth = path_depth(left)
        right_depth = path_depth(right)

        self.header.config(text=f"Duplicate {self.index + 1} of {len(self.pairs)}")
        self.depth_banner.config(text=f"Depths: Left {left_depth} vs Right {right_depth} — choose which to keep")
        self._populate_panel(self.left_frame, left, left_depth)
        self._populate_panel(self.right_frame, right, right_depth)

    def delete_one(self, side_idx):
        pair = self.pairs[self.index]
        target = pair[side_idx]
        try:
            move_to_bin(target)
        except Exception as exc:
            messagebox.showerror("Error", f"Could not send file to bin:\n{exc}")
            return
        self.index += 1
        self.load_current_pair()

    def skip_pair(self):
        self.index += 1
        self.load_current_pair()


def main():
    exe_trashed = auto_bin_old_downloads_exe(DOWNLOADS_FOLDER)
    if exe_trashed:
        print(f"Sent {exe_trashed} old .exe file(s) in Downloads to the bin.")

    pairs = collect_duplicate_pairs(FOLDERS)
    if not pairs:
        print("No duplicate files found.")
        return

    ui_pairs, trashed_count = auto_prune_pairs(pairs)
    print(f"Sent {trashed_count} duplicate file(s) to the Recycle Bin/Trash.")

    if not ui_pairs:
        print("No remaining duplicate pairs left for UI review.")
        return

    app = DuplicateReviewer(ui_pairs)
    app.mainloop()


if __name__ == "__main__":
    main()
# 🦙 Ollama Sync Engine - User Guide

This script is a "manager" for your Ollama models. Instead of manually pulling models one by one, you keep a simple list (a **manifest**) of the models you want. The script then makes sure your computer matches that list.

---

## 📄 1. The Manifest (`models.txt`)
The manifest is a simple text file (located by default at `~/Desktop/models.txt`) that lists the models you want to have installed.

**How to write it:**
*   Put one model per line in the format `name:tag` (e.g., `llama3.2:3b`).
*   Lines starting with `#` are ignored (useful for notes).
*   **Protected Models:** If you start a line with an exclamation mark `!`, that model is **Protected**.
    *   The script will **NOT** try to update it.
    *   The script will **NEVER** delete it, even if you remove it from the list later.
    *   *Example:* `!gpt-oss:20b`

---

## 🚀 2. How to Run the Script

You run the script from your terminal. Here are the most useful ways to use it:

### A. The Standard Sync
Updates everything in your list, removes duplicates, and asks you if you want to delete old models.
```bash
./update_ollama_models.sh
```

### B. The "Check" (Audit) Mode
Shows you a color-coded report of what is installed, what is missing, and what is obsolete **without changing anything**.
```bash
./update_ollama_models.sh --status
```

### C. The "Safe" Mode (Dry Run)
Tells you exactly what the script *would* do (what it would download or delete) without actually doing it.
```bash
./update_ollama_models.sh --dry-run
```

### D. The "Deep Clean" Mode
Automatically deletes obsolete models without asking you for permission.
```bash
./update_ollama_models.sh --prune
```

### E. Using a Different List
If you have a different manifest file or a URL to a list on the web (like a GitHub Gist):
```bash
./update_ollama_models.sh --manifest https://url-to-your-list.txt
```

---

## 🛠️ 3. Key Features Explained

### ⚡ Parallel Updates
To save time, the script updates up to **3 models at once**. If your internet flickers, it will automatically try to download a failed model up to **3 times** before giving up.

### 🧹 Duplicate Removal (Dedup)
Sometimes Ollama has the same model under two different names (tags). The script finds these duplicates and removes the redundant ones to save disk space.

### 🛡️ System Protections
*   **Disk Guard:** Before downloading, the script checks if you have at least **20GB** of free space. If you don't, it stops to prevent your Mac from freezing.
*   **Log Rotation:** It keeps a log of everything it does at `~/.ollama_sync.log`. To prevent this file from getting too huge, it automatically archives it once it reaches 1MB.

### 🔔 macOS Integration
*   **Notifications:** When running in the background, the script will send you a native macOS notification when it finishes or if an error occurs.
*   **Automation:** You can set this script to run every night (e.g., at 3 AM) using the `launchd` setup provided previously.

---

## ❓ Troubleshooting
*   **Log Files:** If something isn't working, check `~/.ollama_sync.log`.
*   **Error "Insufficient Disk Space":** You need to free up at least 20GB on your hard drive before the script will run.
*   **Model not updating:** Check your `models.txt` for typos. Make sure the model follows the `name:tag` format.

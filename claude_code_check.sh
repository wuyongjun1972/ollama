printf '\n=== macOS ===\n'
sw_vers

printf '\n=== Hardware ===\n'
system_profiler SPHardwareDataType |
  grep -E 'Model Name:|Model Identifier:|Chip:|Total Number of Cores:|Memory:'
uname -m

printf '\n=== Installed command locations ===\n'
command -v ollama
command -v claude

printf '\n=== Versions ===\n'
ollama --version
claude --version

printf '\n=== Downloaded / registered models ===\n'
ollama list

printf '\n=== Currently loaded models ===\n'
ollama ps

printf '\n=== Listener on standard Ollama port ===\n'
lsof -nP -iTCP:11434 -sTCP:LISTEN

printf '\n=== Listener on previously used gateway port ===\n'
lsof -nP -iTCP:11435 -sTCP:LISTEN

printf '\n=== Local Ollama version endpoint ===\n'
curl --noproxy '*' --connect-timeout 3 --max-time 10 \
  -sS http://127.0.0.1:11434/api/version

printf '\n\n=== qwen3.8 model metadata ===\n'
ollama show qwen3.8

printf '\n=== Current memory pressure ===\n'
memory_pressure

printf '\n=== Swap usage ===\n'
sysctl vm.swapusage

printf '\n=== Free space on home volume ===\n'
df -h "$HOME"

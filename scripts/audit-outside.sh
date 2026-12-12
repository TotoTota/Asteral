#!/bin/zsh
# Lists anything Asteral (or its engines and tools) has left outside this folder. Prints nothing else when clean.
# Folders of a different app with a similar name (com.asteral.code) are reported separately.
setopt NULL_GLOB EXTENDED_GLOB
T=$(getconf DARWIN_USER_TEMP_DIR); C=$(getconf DARWIN_USER_CACHE_DIR)
found=0
for p in ~/Library/{Caches,WebKit,HTTPStorages,"Saved Application State","Application Support",Preferences,Logs/DiagnosticReports}/*(#i)asteral* \
         $T*(#i)asteral* $C*(#i)asteral* ~/.cache/whisper ~/.cache/torch ~/Library/Caches/torch ~/.numba_cache \
         ~/.safeagents ~/.cache/uv ~/.local/share/uv ~/.config/uv ~/Library/Caches/uv; do
  [[ -e "$p" ]] || continue
  if [[ "$p" == *com.asteral.code* || "$p" == *"Application Support/Asteral Code"* ]]; then print "other app (not this project): $p"; continue; fi
  print "outside: $p"; found=1
done
(( found )) && exit 1 || print "Nothing from this project outside the folder."

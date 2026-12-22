#!/usr/bin/env sh

source "$HOME/.config/sketchybar/colors.sh"

# No AppleScript here on purpose: any `tell application "Spotify"` query
# launches Spotify when closed and pulls Spotify 1.3+ to the front when open.
case "$SENDER" in
    spotify_change)
        # $INFO is the userInfo of com.spotify.client.PlaybackStateChanged
        STATE=$(echo "$INFO" | python3 -c "import sys,json; d=json.load(sys.stdin); print(d.get('Player State','').lower())" 2>/dev/null)
        ARTIST=$(echo "$INFO" | python3 -c "import sys,json; d=json.load(sys.stdin); print(d.get('Artist',''))" 2>/dev/null)
        TRACK=$(echo "$INFO" | python3 -c "import sys,json; d=json.load(sys.stdin); print(d.get('Name',''))" 2>/dev/null)
        ;;
    media_change)
        STATE=$(echo "$INFO" | python3 -c "import sys,json; d=json.load(sys.stdin); print(d.get('state',''))" 2>/dev/null)
        ARTIST=$(echo "$INFO" | python3 -c "import sys,json; d=json.load(sys.stdin); print(d.get('artist',''))" 2>/dev/null)
        TRACK=$(echo "$INFO" | python3 -c "import sys,json; d=json.load(sys.stdin); print(d.get('title',''))" 2>/dev/null)
        ;;
    *)
        # Startup/forced runs: leave the widget as is until Spotify reports a change.
        exit 0
        ;;
esac

if [ "$STATE" = "playing" ]; then
    sketchybar --set spotify drawing=on label="$ARTIST - $TRACK"
else
    sketchybar --set spotify drawing=off
fi

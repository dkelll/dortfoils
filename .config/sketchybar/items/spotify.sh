#!/usr/bin/env sh

# Spotify broadcasts this notification on every play/pause/track change.
# Listening to it avoids AppleScript, which pulls Spotify 1.3+ to the front.
sketchybar --add event spotify_change com.spotify.client.PlaybackStateChanged \
    --add item spotify right \
    --subscribe spotify spotify_change media_change \
    --set spotify \
        updates=on \
        icon.drawing=off \
        label.font="$FONT:Regular:12.0" \
        label.color=$OVERLAY1 \
        label.max_chars=30 \
        width=200 \
        scroll_texts=on \
        drawing=off \
        script="$PLUGIN_DIR/spotify.sh"

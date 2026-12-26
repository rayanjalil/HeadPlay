# Set up Spotify

HeadPlay needs a client ID from Spotify. It uses PKCE sign-in, so there is no client secret. If the
dashboard shows you one, do not copy it into this project.

1. Sign in at <https://developer.spotify.com/dashboard> with a Premium account. Spotify's development-mode
   rules, as of February 2026, require the app's owner to have Premium.
2. Choose **Create app**. Any name and description will do.
3. Under **Redirect URIs**, add exactly:

       headplay://spotify-callback

4. Under the APIs you plan to use, select **iOS** and **Web API**.
5. Save, then open the app's settings. In the iOS section, add the bundle ID you set as `HEADPLAY_BUNDLE_ID`.
6. Copy the **Client ID**, 32 letters and digits, into `Config/Local.xcconfig`:

       SPOTIFY_CLIENT_ID = 0123456789abcdef0123456789abcdef

7. Build and run, then choose **Connect Spotify** in the app.

`Config/Local.xcconfig` is ignored by Git.

To let someone else use your build, add their Spotify account under **User Management**. Development mode
allows only a handful of users.

## If something goes wrong

| Message | Cause |
| --- | --- |
| This build has no Spotify client ID | `Local.xcconfig` is missing, or the ID is not 32 hexadecimal characters |
| INVALID_CLIENT: Invalid redirect URI, on Spotify's page | The URI in step 3 does not match exactly |
| Spotify only lets Premium accounts be controlled | The signed-in listener does not have Premium |
| Nothing is playing | Start a song in Spotify first. Skips need an active device |
| Your Spotify sign-in expired | Spotify ends sign-ins after 180 days. Connect again |
| Spotify app: Not linked | Spotify is asleep. Choose **Open Spotify and start playing**. Online control works regardless |

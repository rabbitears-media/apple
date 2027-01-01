# Manual checks
Checks that need a person, judged on the images `make screenshots` writes,
plus anything a device must show.

------------------------------------------------------------------------
## Every device
- No half-loaded art and no debug overlay in any image; every image of
  `screenshots/`.
- Avatars: each person is drawn by the shared avatar view, a Gravatar where
  the person has one, never a monogram left in its place, and the same place
  shows an avatar or plain text alike on every client;
  `screenshots/*/05-whos-watching.png` and
  `screenshots/*/07-watch-together.png`.
- While a Gravatar loads, the monogram shows, and the Gravatar fades in
  quickly once loaded; open Who's watching on a device with a cold cache.
- Home's Continue Watching features Sprite Fright, with the Christmas row
  (Merry Movies) in view where the layout has room;
  `screenshots/*/01-home.png`.
- Every movie station shows its art; `screenshots/*/06-stations.png`.
- The player is paused near 2:48 with its controls showing;
  `screenshots/*/03-player.png`.
- Skip Intro and Skip Credits, against a server with skip segments on and an
  episode whose intro and credits it found: the button shows bottom right
  while the intro plays, with the controls up or not, and skips to the
  intro's end; with Intros on Skip automatically the intro skips once by
  itself, and a seek back into it shows the button instead; Skip Credits on
  credits that run to the end brings up Up next.
- Requests, against a server with requests on and a working TMDB key, signed
  in as an adult: the profile menu offers it; Browse shows Trending, Popular
  movies, Popular shows, Upcoming movies and Upcoming shows as rows of
  posters with a status badge on each title held or requested; a search
  groups Movies then TV; a movie, a collection's movie and a show's seasons
  request from their pages and show the new state at once; My requests
  withdraws; with the server off or unreachable the entry and the screens
  are disabled and say "Needs the server" where the app shows a hint; turning
  requests off in the server's settings ends the screens.

------------------------------------------------------------------------
## iPhone and iPad
- Now Playing: Shuffle, Repeat and Stop are icons without text; the title is
  not cut short while there is room; the clocks and transport controls are
  whole and on screen; `screenshots/iphone/04-now-playing.png` and
  `screenshots/ipad/04-now-playing.png`.
- On an iPad, Preferences > Downloads says "On this iPad"; open it on an
  iPad.

------------------------------------------------------------------------
## Apple TV
- Now Playing: Previous, Next, Shuffle, Repeat and Stop are icons without
  text, and the row is whole and on screen; `screenshots/tv/04-now-playing.png`.
- Settings matches Roku's arrangement: the avatar beside "Settings" over the
  profile's name; the sections in one panel, ruled into three groups; the
  focused section's settings dimmed on the right, none for Credits,
  Troubleshooting and What's new; deeper, a breadcrumb, its last crumb in the
  accent, with the panels slid left.
- In Settings, Right or Select moves in and Left or Back moves out, focus
  returning to the row or section it came from; a skip amount, language or
  Home row's list and the Monogram color grid open on the right with focus
  on the checked choice, and stay open after a choice saves.
- The Monogram color grid is four discs to a row, the current color ticked
  in white apart from the focus ring; Left from its first column moves out,
  and its other edges hold.
- In the player, Skip Intro or Skip Credits never takes focus by itself; Up
  from the seek bar while it shows brings the controls up with focus on it,
  first in the button row, and with the controls hidden it shows as a pill
  bottom right.

------------------------------------------------------------------------
## Mac
- Now Playing: the title is not cut short while there is room, and the
  clocks and transport controls are whole;
  `screenshots/macos/04-now-playing.png`.

------------------------------------------------------------------------
## CarPlay
- `make screenshots-carplay` needs an iPhone connected to this Mac with the
  checkout's build signed in to the demo as Maya, and Apple's CarPlay
  Simulator; the CarPlay screen of the iOS simulator does not run the app.
- The Road Trip playlist lists its tracks with art, and Now Playing shows
  Monkeys Spinning Monkeys from it; `screenshots/carplay/01-playlist.png` and
  `screenshots/carplay/02-now-playing.png`.


------------------------------------------------------------------------
*End of Manual checks*

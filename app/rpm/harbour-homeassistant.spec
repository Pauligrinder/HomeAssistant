# Harbour packages must not provide/require private bundled libs.
%define __provides_exclude_from ^%{_datadir}/.*$
%define __requires_exclude ^libQMapLibre.*$

Name:       harbour-helmsman
Summary:    Semi-native Home Assistant client
Version:    0.6.16
Release:    1
License:    ASL 2.0
URL:        https://github.com
Source0:    %{name}-%{version}.tar.bz2
Requires:   sailfishsilica-qt5 >= 0.10.9
Requires:   qt5-qtcore
Requires:   qt5-qtdeclarative
Requires:   qt5-qtgraphicaleffects
Requires:   qt5-qtnetwork
Requires:   qt5-qtpositioning
Requires:   qt5-qtdeclarative-import-positioning
Requires:   qt5-qtdbus
Requires:   sailfish-components-webview-qt5
Requires:   nemo-qml-plugin-dbus-qt5
Requires:   nemo-qml-plugin-notifications-qt5
Requires:   nemo-qml-plugin-contextkit-qt5
Requires:   nemo-qml-plugin-configuration-qt5
BuildRequires:  pkgconfig(sailfishapp) >= 1.0.2
BuildRequires:  pkgconfig(Qt5Core)
BuildRequires:  pkgconfig(Qt5Qml)
BuildRequires:  pkgconfig(Qt5Quick)
BuildRequires:  pkgconfig(Qt5Network)
BuildRequires:  pkgconfig(Qt5Positioning)
BuildRequires:  pkgconfig(Qt5DBus)
BuildRequires:  pkgconfig(qt5embedwidget)
BuildRequires:  mapboxgl-qml >= 2.0.0
BuildRequires:  qmaplibregl >= 2.0.0
BuildRequires:  patchelf
BuildRequires:  desktop-file-utils

%description
Semi-native Home Assistant client. Connect to a Home Assistant instance
by IP or hostname, then log in with username/password and optional TOTP
two-step verification. Receives companion notifications over a WebSocket
push channel after mobile_app registration, and reports battery, Wi-Fi, and
location sensors via the mobile_app webhook. Selected lights, switches,
scripts, and ACs can be shown on the app cover and as a third-party
Events View widget.

%prep
%setup -q -n %{name}-%{version}

%build
%qmake5
make %{?_smp_mflags}

%install
rm -rf %{buildroot}
%qmake5_install

desktop-file-install --delete-original \
  --dir %{buildroot}%{_datadir}/applications \
  %{buildroot}%{_datadir}/applications/*.desktop

# Vendor MapLibre (same Harbour pattern as Pure Maps / Latauskartta).
mkdir -p %{buildroot}%{_datadir}/%{name}/lib/qml/MapboxMap
cp -a %{_libdir}/libQMapLibre.so.3* %{buildroot}%{_datadir}/%{name}/lib/ || \
  cp -a %{_libdir}/libQMapLibre.so* %{buildroot}%{_datadir}/%{name}/lib/
cp -a %{_libdir}/qt5/qml/MapboxMap/* %{buildroot}%{_datadir}/%{name}/lib/qml/MapboxMap/
# Sailfish QtPositioning import is 5.4 in allowed Harbour APIs.
if [ -f %{buildroot}%{_datadir}/%{name}/lib/qml/MapboxMap/MapboxMapGestureArea.qml ]; then
  sed -i 's/QtPositioning 5.3/QtPositioning 5.4/g' \
    %{buildroot}%{_datadir}/%{name}/lib/qml/MapboxMap/MapboxMapGestureArea.qml
fi
chmod -x %{buildroot}%{_datadir}/%{name}/lib/*.so* 2>/dev/null || true
chmod -x %{buildroot}%{_datadir}/%{name}/lib/qml/MapboxMap/*.so* 2>/dev/null || true
# Point the QML plugin at the private lib dir (device may lack system MapLibre).
for so in %{buildroot}%{_datadir}/%{name}/lib/qml/MapboxMap/*.so* \
          %{buildroot}%{_datadir}/%{name}/lib/libQMapLibre.so*; do
  [ -e "$so" ] || continue
  patchelf --set-rpath %{_datadir}/%{name}/lib "$so"
done

%files
%defattr(-,root,root,-)
%{_bindir}/%{name}
%{_datadir}/%{name}
%{_datadir}/applications/%{name}.desktop
%{_datadir}/icons/hicolor/*/apps/%{name}.png
%{_datadir}/lipstick/eventswidgets/%{name}.json
%{_datadir}/translations/%{name}_eng_en.qm
%{_datadir}/jolla-settings/entries/%{name}.json
%{_datadir}/dbus-1/services/org.helmsman.%{name}.ui.service
%config %{_sysconfdir}/sailjail/permissions/%{name}.profile

%changelog
* Sun Dec 27 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.6.16-1
- Pause live state updates and widget polling while the display is off, with optional UnifiedPush notifications (thanks @Paludan / Lee Paludan).
- Add Auto location mode that only runs GPS when the phone moves, and serialize Events view widget entity fetches (thanks @Paludan / Lee Paludan).

* Wed Dec 23 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.6.15-1
- Add Entity details level setting (Minimal / Some / A bit more / Everything) and hide redundant pulley items.
- Show full supported device controls on the details page (including light effects, flash, and per-domain controls).
- Open media browser images in a lazy-loaded swipeable gallery with "Download to device" pulley action.
- Add About page, cover/valve buttons in Entities card, configured card names, tab/badge/cover polish, and card action/visibility fixes.

* Fri Dec 04 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.6.14-1
- Dashboard tabs fill the page, share the width evenly, and open the pulley above the tabs.
- Views are built before they are swiped to, so changing tabs stays smooth.

* Fri Dec 04 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.6.13-1
- Fix the dashboard page failing to load. Sailfish 5.2 tabs are TabView and TabBar.

* Fri Dec 04 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.6.12-1
- Swipeable dashboard tabs, registry names, and compact inline tile controls.
- Cover opening/closing stays visible, and area tiles show sensors and alerts.
- Entity page keeps this entity's controls, with history, details, and device in the pulley.

* Fri Nov 20 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.6.11-1
- Native select/input_select ComboBox and button/input_button Press on entities and more-info (#93).
- button/input_button toggle now calls press instead of turn_on.
- Wi-Fi Away when off home network without GPS; webhook timeouts/retries (#92).
- Thanks to Lowxorx and vivia for these contributions.

* Tue Nov 17 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.6.10-1
- Suspend Lovelace websocket after 60s backgrounded to cut idle CPU (#90).
- Persist/restore internal vs external endpoint across restarts (#90).
- Improve tile light controls: hue picker, slider layout, Kelvin/mireds (#89).
- Thanks to vivia and Lowxorx for these contributions.

* Tue Nov 10 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.6.09-1
- Native Frigate Modern card with go2rtc/MSE playback and MJPEG fallback.
- Weather forecast card shows MDI icons for current and forecast conditions.
- Thanks to Lowxorx for these contributions (#87).

* Wed Nov 04 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.6.08-1
- Settings → Apps → Helmsman: Open Helmsman settings (Browser-style D-Bus).
- Allow sailjail ownership of widget/settings D-Bus names so Events View works.
- Open settings after splash when the page stack is idle (cold start).

* Tue Nov 03 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.6.07-1
- Events View notification action buttons (incl. URI actions).
- Re-register mobile_app when push subscribe returns webhook not_found.
- Improve French translations.
- Thanks to Lowxorx for these contributions (#82).

* Tue Nov 03 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.6.06-1
- Media browser Local entry: browse HA media sources and open files in-app.

* Mon Nov 02 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.6.05-1
- Native media browser; tile/badge layout fixes; collapsable fold shield.
- Fix logout/relogin after HA mobile_app device delete (stale webhookId).
- Optional pulley native/web toggle; next_alarm sensor; cover live location.

* Fri Oct 30 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.6.04-1
- Fix MapPage crash on open: never seed MapLibre with NaN center / zero size.
- Let compact EntityMap cards fill their chrome (no side padding / row height).
- Pad the view tab bar left of the back indicator on non-primary dashboards.

* Fri Oct 30 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.6.03-1
- Delay nested collapsable content so expand tap does not open the map.
- Sink MapPage input so taps cannot fall through to the dashboard below.
- Only type:panel views use in-place MapLibre; stacks/grids stay EntityMap.

* Fri Oct 30 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.6.02-1
- Tear down MapLibre before page pop to avoid Mali heap aborts.
- Fix map cards inside collapsable-cards; break MapCard fillHeight loop.

* Fri Oct 30 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.6.01-1
- Interactive MapLibre fullscreen maps; strategy map views; vendored Chum libs.
- Cover/Events favorites for locks, covers, fans, and similar domains.
- History range picker with day separators; zone-exit hysteresis.
- Map pages use a pill back button so horizontal pan works.

* Sun Oct 25 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.5.12-1
- Always send location_name so HA zone state matches the cover.
- Gate in_zones on Core >= 2026.6 so older HA no longer silently drops updates.

* Sat Oct 24 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.5.11-1
- Location presets gate Android-style zone transitions, accuracy matching, and confirmatory GPS seeks.
- Successful webhook posts advance the send clock; failed location updates can retry.

* Fri Oct 23 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.5.10-1
- Cover shows current zone (icon/color) and endpoint when both URLs are set.
- History list leaves the active state's end time open-ended.

* Fri Oct 23 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.5.9-1
- Match layout-card column count to the webview scale (pixelRatio × 1.2) and margins.

* Fri Oct 23 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.5.8-1
- Scale layout-card column width by Theme.pixelRatio so phones match the webview.

* Fri Oct 23 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.5.7-1
- Internal connection always reports home when the setting is enabled.
- Icon-only view tabs get horizontal padding and a press opacity fade.

* Fri Oct 23 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.5.6-1
- Map cards honor show_all and geo_location_sources; titles overlay the map.
- layout-card horizontal/vertical packing matches HACS column width rules.
- View tabs show title and/or icon and respect subview and visible settings.
- Location reporting stays put near home and seeks less after Wi-Fi snaps.
- Dashboard backgrounds respect EXIF orientation and load at a smaller size.
- Maps under the notch keep markers and titles below the cutout.

* Wed Oct 21 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.5.4-1
- Pad native dashboards below the screen notch; content can still scroll
  under it.
- Honor Lovelace view and dashboard background images.
- Person more-info shows the entity picture as a circular avatar when set.

* Wed Oct 21 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.5.3-1
- Native renderers for common HACS cards: horizon, auto-entities, mushroom
  title/light, collapsable cards, and blank button-card spacers.
- Button cards toggle on tap and open details on hold; double-tap waits
  briefly when double_tap_action is set.
- Unknown custom components show a clear unsupported message.

* Wed Oct 21 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.5.2-1
- Unknown Lovelace roots such as custom:horizontal-layout still show their
  cards; horizontal and vertical layout words pick a sensible packing.
- Ignore stale GeoClue / cached GPS fixes so location does not jump to an
  old city from another app's leftover position.
- Soft-merge entity states after reconnect, and refresh person status
  including battery helpers.
- Collapse noisy history legends when a sensor has many states.

* Mon Oct 12 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.5.1-1
- Picture-glance no longer freezes the phone when a live camera opens.
- Glance tap opens camera details, and live video resumes after returning.
- Picture, picture-entity, and picture-elements size to the image and fill
  the card without a chrome strip under the photo.

* Fri Oct 09 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.5.0-1
- Cards, chips, and rows dim while pressed so a tap is visible.
- Button cards honor show_name, show_icon, show_state, icon_height, and color.
- Grid cards place one child per cell, so a row of buttons no longer wraps
  early or overflows the view.

* Fri Oct 09 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.4.9-1
- Settings has a Debug section. File logging can be turned off, and touch
  actions can be written into the same daily log.

* Thu Oct 08 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.4.8-1
- Switching from the web dashboard to native opens the dashboard that was
  on screen, or the profile default, instead of the generated Overview.
- A view with more than 50 cards is split into pages, with previous and
  next arrows, so Overview does not freeze the app.

* Wed Oct 07 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.4.7-1
- Pictures redraw the first time the app returns from the background.
- Rounded pictures, including map faces, are scaled and center-cropped
  instead of showing the top-left corner of the photo.

* Wed Oct 07 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.4.6-1
- Pictures load on the first open. Returning from the background still redraws
  them after Sailfish drops their textures, without clearing the source while
  the first decode is in progress.
- Each picture, map tile, cover watermark, and Events view icon shows its own
  spinner while it is loading.

* Wed Oct 07 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.4.5-1
- Events view settings describes the Helmsman widget under its switch.
- Pictures, maps, camera streams, the cover, and Events view icons redraw
  after the app returns from the background. Sailfish drops their OpenGL
  textures, and an image that still says it is ready will not load again
  until its source is assigned once more.

* Wed Oct 07 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.4.4-1
- Interface texts now come from one plain file per language, so a translation
  can be updated by editing the text next to its key.

* Wed Oct 07 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.4.3-1
- Native dashboard no longer freezes on "Loading dashboard" when the phone
  cannot create OpenGL framebuffers. Rounded pictures, map photos, the cover
  glyph, and the calendar grid are drawn in software.
- History and apex charts keep their last frame when the app is backgrounded.
- Settings copy for the cover, Events View, and connection is shorter.

* Tue Oct 06 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.4.2-1
- Edit dashboard from the native pulley opens that dashboard in the webview
  in edit mode, for administrators on storage-mode dashboards only.
- More-info lights: brightness, color temperature, color, and group members.
- Picture-card titles and grid layout survive opening More info; entity rows
  show action buttons.
- Keep a separate webview blur snapshot per dashboard and for Settings.

* Wed Sep 30 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.4.1-1
- Native Silica Lovelace is the default home screen; empty or custom-HTML
  dashboards offer a switch back to webview-based dashboards.
- More-info shows last changed/updated and a state history timeline for
  non-numeric entities.
- History graph cards draw numeric lines or categorical state bars with
  grid, timestamps, and y-axis values.
- Picture elements cards render image overlays, action buttons, and
  conditional elements more faithfully.

* Thu Sep 24 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.3.18-1
- Native dashboard Settings opens Helmsman settings; add a Home Assistant
  settings button that opens the web UI /config page.
- Hide Lovelace items when visibility conditions fail or the entity is
  registry-hidden; grey out disabled and unavailable entities.
- Todo lists keep completed items collapsed behind a toggle, and allow
  renaming items while editing.

* Tue Sep 22 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.3.17-1
- Translate the native UI into Finnish plus many European and East Asian
  locales, with a searchable language picker. System follows the Home
  Assistant profile language when signed in.
- Collapse Settings into ExpandingSections; scripts show Run instead of Off.
- Fix Home Assistant picture uploads via Sailfish ImagePicker (Pictures
  and MediaIndexing permissions).
- Todo completed lists can expand/collapse; custom calendar week
  navigation follows “now” until you page away.

* Fri Sep 18 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.3.16-1
- Apply native dashboard actions immediately and show a spinner until
  Home Assistant confirms the new state.

* Fri Sep 18 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.3.15-1
- Keep the UI alive when Wi-Fi drops: open the HA websocket on an
  IO thread, skip ConnMan proxy lookup, and retry after a stuck TLS
  connect instead of freezing the event loop.
- Parse custom calendar titles with the same Wilma subject mapping
  as the Lovelace JS card.

* Thu Sep 17 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.3.14-1
- Stack extra native dashboards so the Silica back swipe reveals
  the previous dashboard instead of an empty underlay.
- Rename the native pulley item to Settings.
- Stop Home Assistant settings from flashing a duplicate Back to
  dashboard row while scrolling.

* Thu Sep 17 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.3.13-1
- Restore the Silica back swipe on a non-default native dashboard
  via an underlay page, without stacking a second live home.
- Stop Home Assistant settings from flashing when tapping Back to
  dashboard, and set its subtitle to Return to the native dashboard.

* Thu Sep 17 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.3.12-1
- Stop stacking a second native home page, which made dashboard
  changes and back swipes run twice.
- Return to the default native dashboard from the left edge.
- Drop Helmsman settings from the native pulley; open it from
  Companion app in Home Assistant settings.
- Keep a way out of HA settings: swipe back on /config, and Back
  to dashboard under Companion app.

* Thu Sep 17 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.3.11-1
- Keep the Silica page-back swipe off while the settings web view
  has in-page history, and restore it at the entry URL.
- When the native dashboard is on, offer Back to dashboard under
  Companion app on the Home Assistant settings root.
- A native dashboard other than the default is swipe-back to the
  default dashboard.

* Thu Sep 17 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.3.10-1
- Restore the page-back swipe on Home Assistant settings and drop
  the extra header that covered the /config web view.

* Thu Sep 17 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.3.9-1
- Open Home Assistant settings from the native dashboard pulley.
- Disable the page-back swipe on /config so HA can navigate, and
  offer Return to dashboard from the settings pulley instead.

* Thu Sep 17 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.3.8-1
- Show a 24h history graph on entity details when the state is
  numeric, plus related device sensors and controls.
- Keep the UI alive when leaving home Wi-Fi: close the old TLS
  websocket off the GUI thread and keep dashboard state instead of
  reloading every entity.
- Native todo-list cards show items, honour a custom title, and
  support add, reorder, and delete.

* Tue Sep 15 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.3.7-1
- Do not reserve a title row on glance cards that have no title.

* Tue Sep 15 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.3.6-1
- Lay out glance cards in a compact column grid: five columns by
  default, or the configured count, wrapping with empty space on the
  right instead of stretching tiles.

* Tue Sep 15 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.3.5-1
- Open sidebar add-ons at their ingress or iframe URL so the Home
  Assistant header and sidebar never load.
- Keep the UI alive when Wi-Fi drops and Helmsman switches to the
  external URL instead of freezing on a reused Qt 5.6 SSL websocket.

* Sun Sep 13 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.3.4-1
- Open sidebar add-on pages in the web view and stay on that path
  instead of bouncing back to the default dashboard.

* Sun Sep 13 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.3.3-1
- Include sidebar add-ons next to Lovelace dashboards in the Change
  dashboard picker. Lovelace-like panels stay native; ingress panels
  open in the web view.
- Keep person-status, person-info, ApexCharts, and calendar cards
  updating after the first paint.
- Honour Lovelace grid rows so cards fill the reserved height, and
  show light favorite-color swatches and color-temperature sliders.
- Resolve entity icons from the registry and Home Assistant icon packs,
  not only state attributes.
- Write daily diagnostic logs to Documents/Helmsman for lockups and
  connection faults.

* Thu Sep 10 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.3.2-1
- Play live camera streams on the native details page from Home Assistant
  MJPEG, instead of a still snapshot.
- Draw Lovelace map cards and entity locations with OpenStreetMap tiles.
  A panel map fills the view, fits every listed person, and uses their
  pictures as markers.
- On the internal URL, home reports include the Home zone coordinates so
  the device is placed on the map without turning GPS on.
- Choose the Home Assistant web UI engine (stock Gecko, ESR153, or Atlantic
  WPE) from settings. A Sailjail profile lets Atlantic's WebKit load.

* Wed Sep 09 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.3.1-1
- Honour Lovelace confirmation on the native dashboard with an Allow/Deny
  prompt for scripts and taps that define it.
- Optional Gecko ESR153 webview when sailfish-browser-next153 is installed;
  off by default, and a restart is required to switch engines.
- Load only one webview engine per process so toggling ESR153 cannot crash
  Helmsman.
- Draw native dashboard MDI icons from the font instead of cached PNGs.

* Mon Sep 07 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.3.0-1
- Render native cards for the person-status, custom-calendar, and ApexCharts
  custom Lovelace cards.
- Fix dashboard icons by keeping the MDI renderer out of the QML scope that
  shadowed it.
- Show pictures edge to edge and clipped to the card corners, with
  picture-entity names overlaid on the image.
- Collapse conditional cards and rows whose conditions are not met, and drop
  the space reserved for missing titles.
- Support entities-card headers and footers, and honour names set in the
  Lovelace config.
- Replace the dashboard combo box with a pulley entry that opens a dashboard
  picker, show view tabs as icons, and start on the profile's default
  dashboard.
- Rebuild the climate card with the mode pills and temperature slider used by
  the events view.
- Read calendars over REST and keep data URIs out of media requests.

* Fri Sep 04 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.2.24-1
- Fix native dashboard images by fetching binary media correctly, following
  redirects, validating responses, and refreshing entity-backed images.
- Render dashboard MDI icons after the renderer becomes ready and provide a
  fallback for unknown icons.
- Add page margins and more space between native dashboard cards.

* Fri Sep 04 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.2.23-1
- Fix the native dashboard: switching dashboards and view tabs now works,
  cards receive their config before they load so images and content appear,
  and entity state changes reach the UI live instead of freezing at the
  first value. Entities-card rows for toggleable entities show a switch.

* Fri Sep 04 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.2.22-1
- Load native Lovelace dashboards that have no saved config (auto-gen
  Overview) instead of showing "No config found." Selecting a listed
  dashboard now requests that dashboard's url_path.

* Fri Sep 04 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.2.21-1
- Optional native Lovelace dashboard renderer (Settings → Dashboard), off
  by default. The Home Assistant web UI remains the home screen until it
  is turned on. Custom cards, energy, and the map still open in the web
  view.

* Thu Sep 03 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.2.20-1
- Keep each stale location acquisition active for up to 45 seconds so a
  cached or coarse first result can be replaced by a current GPS fix.
- Preserve the provider timestamp when scheduling the next acquisition.

* Thu Sep 03 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.2.19-1
- Ping the Home Assistant notification websocket every two minutes and
  reconnect if pong is missing, so a half-open socket no longer reports
  Client is not connected.

* Wed Sep 02 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.2.18-1
- Recognize Nordpool-style series on data and prices_by_date attributes,
  not only raw_today/today/prices, and ignore timestamp sensor states
  when showing the current graph value.
- Draw min and max values on Events View graph and history watermarks.

* Wed Sep 02 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.2.16-1
- Move Events View reorder and remove (drag onto the bin) from the
  widget into Events View favorites settings.
- Draw Events View graph and sensor history watermarks in the app and
  show them as cached images, so the widget no longer freezes or flashes
  while painting Canvas graphs.
- Add search on cover and Events View favorites that filters every
  entity list, and keep long sensor lists collapsed until you type.

* Tue Sep 01 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.2.15-1
- Keep reporting home on the internal connection so Home Assistant does
  not time the device tracker out to away.
- Add Update location now in settings.
- Events View AC long-press now sets target temperature, fan Auto, and
  vane Auto/Swing when the climate entity supports them.
- When the Helmsman Events View widget is enabled, Home Assistant
  notifications appear as colored cards there instead of in the system
  notification list.
- Add a setting to disable notification tints on the app cover.
- Events View cards can be reordered by dragging, or dropped on a bin to
  remove them.
- Events View can show graphs of sensors that already publish a
  today/tomorrow series, such as Nordpool electricity prices.
- Events View can also show any sensor: the current value, with the last
  24 hours as a watermark graph on the card.

* Mon Aug 31 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.2.14-1
- Tell Events View when Helmsman is not running, and offer Choose
  favorites when nothing is selected.
- Add a Settings → Events view description for the Helmsman widget.
- Cover and Events View favorites can include switches, scripts, and ACs.
  Scripts have no on/off state: the cover runs them; Events View shows
  Run and Cancel. ACs toggle on the cover; Events View also offers mode,
  fan speed, and vane positions.
- Events View long-press on a light also offers color temperature and
  common-color swatches when the bulb supports them.

* Mon Aug 31 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.2.13-1
- Fix launch showing a blank white screen: LocationReporter bound
  PositionSource.updateTimeout, which is not in the QtPositioning 5.2
  import, so the main window failed to load.
- Instantiate GeoClue D-Bus listeners only after location reporting is
  enabled, so GPS activation cannot block the first frame.

* Mon Aug 31 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.2.12-1
- Add native switches to disable individual mobile_app sensors from settings.
- Add location settings: update mode, optional home-on-internal, and a stale
  timeout (default 15 minutes) before Helmsman requests GPS itself.
- Stop continuous GPS: reuse other apps' GeoClue fixes, and never fetch GPS
  on an internal connection.

* Sun Aug 30 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.2.11-1
- Add a third-party Events View widget for selected lights, registered via
  lipstick eventswidgets JSON without overriding system files.
- Keep cover and Events View favorites as separate lists; existing cover
  favorites stay on the cover, Events View starts empty.
- Event cards use the cover tint, rounded corners, and MDI watermarks.
  Tap toggles a light; long-press on dimmable lights opens brightness.
- Refresh the widget only while the Events View is visible.

* Sat Aug 29 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.2.10-1
- Fix cover favorites freezing the app the same way sensors did: the cover
  poller no longer fetches states from inside the login reply handler or
  immediately on an internal/external switch.

* Fri Aug 28 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.2.9-1
- Fix the app freezing on launch and on internal/external switches: mobile_app
  sensors now start after the dashboard has loaded, and their first webhook
  calls are spaced out instead of all firing at once.
- Delay GPS start until sensors are running, so Geoclue cannot block the UI.
- Store settings inside the Sailjail-visible config directory so sensor and
  connection preferences survive launches from the app grid.
- Revert the 0.2.8 endpoint changes (request timeouts, internal-to-external
  fallback, splash error screen) that were chasing the wrong root cause.

* Thu Aug 27 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.2.8-1
- Treat Wi-Fi as connected only when it is ConnMan's default route (online).
- If the internal URL times out, fall back to the external address.
- Show a connection-failed error with Settings on the splash instead of hanging.
- Report Wi-Fi as null in Home Assistant when it is not connected.

* Thu Aug 27 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.2.7-1
- Fix external connections freezing the app after sign-in (cover poller
  no longer downloads every Home Assistant state on the UI thread).
- Load the dashboard via /lovelace and then switch to the default panel,
  so Nabu Casa no longer gets stuck on a root-URL auth bounce.

* Thu Aug 27 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.2.6-1
- Show selected lights on the app cover, with paging when there are many.
- Leave Internal URL empty when there is only one address; skip switching.
- Open Home Assistant's default dashboard; Companion app opens Helmsman settings.
- Refresh access tokens before they expire so cover and push stay authenticated.

* Wed Aug 26 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.2.5-1
- Report battery, Wi-Fi, OS version, and location via the mobile_app webhook.
- Mark the device as home when using the internal URL (configurable).
- Improve location seeking with Wi-Fi/GPS hybrid fixes and ConnMan GPS power.

* Mon Aug 24 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.2.4-2
- Switch to the external URL on mobile data instead of staying on the LAN address.
- Renew the access token before it expires so the push channel stops causing
  invalid-authentication warnings in Home Assistant.

* Mon Aug 24 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.2.4-1
- Keep the live dashboard on resume instead of showing the loading overlay.

* Fri Aug 21 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.2.2-1
- Internal/external URL configuration with WiFi-based endpoint selection.
- Theme-aware dashboard loading overlay; larger cover watermarks.

* Thu Aug 20 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.2.0-1
- Fix app cover when notifications include tag or group data.

* Thu Aug 20 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.1.9-1
- Register as mobile_app and receive notifications over WebSocket.

* Wed Aug 19 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.1.3-1
- Rename app/package to Helmsman (harbour-helmsman).

* Wed Aug 19 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.1.2-1
- Launch directly on connection screen; restore session in background.

* Wed Aug 19 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.1.1-1
- Fix startup routing to connection/login screens.
- Embed Lovelace dashboard via WebView with token handoff.

* Wed Aug 19 2026 Pauli Kettunen <pauligrinder@gmail.com> - 0.1.0-1
- Initial packaging: instance connection and login with OTP.

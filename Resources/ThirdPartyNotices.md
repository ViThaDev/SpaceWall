# Third-party software

SpaceWall dynamically links the official VLCKit 3.7.3 framework, including libVLC.
VLCKit is copyright VideoLAN and its contributors and is distributed under the
GNU Lesser General Public License, version 2.1 or later. The full license is
included in VLCKit-COPYING.txt. Individual bundled codecs may have their own
notices in the corresponding source tree.

- Framework release: https://download.videolan.org/cocoapods/prod/VLCKit-3.7.3-319ed2c0-79128878.tar.xz
- Corresponding VLCKit source and build instructions: https://code.videolan.org/videolan/VLCKit/-/tree/319ed2c0
- Corresponding VLC source: https://code.videolan.org/videolan/vlc/-/tree/79128878
- Project: https://www.videolan.org/vlc/libvlc.html

The framework is embedded as a separate dynamically linked framework in the app's
Contents/Frameworks directory. You can replace it with a compatible modified build
and re-sign the local app using codesign --force --deep --sign - SpaceWall.app.
The bootstrap script changes only the framework install name to an @rpath form
and applies an ad-hoc signature; no VLC source modifications are made.

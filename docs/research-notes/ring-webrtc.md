# Ring WebRTC live view and two-way talk feasibility spike

Last updated: 2026-12-15

This note is an evidence spike for one question: can HOMEos show Ring live view and support two-way talk entirely on the iPad, with no HOMEos-operated server or bridge, using only Ring's own cloud services for authentication/signalling?

It is not live-device evidence. Per the project safety rule, no real Ring account or device was contacted for this spike. The protocol evidence below is source-level evidence from current community implementations plus compile/binary inspection of candidate iOS WebRTC frameworks.

## 1. Evidence sources

| Source | Exact inspected revision/version | Licence | Role in this note |
|---|---|---|---|
| [`dgreif/ring`](https://github.com/dgreif/ring/tree/7e3264bee8614a03952829666d8ebd8b0abbbbf0) (`ring-client-api` 15.0.0) | commit `7e3264bee8614a03952829666d8ebd8b0abbbbf0` (2026-12-12) | MIT | Primary implementation evidence for the unofficial Ring WebRTC signalling protocol, codec choices, RTP/media direction and session lifecycle. |
| [`python-ring-doorbell/python-ring-doorbell`](https://github.com/python-ring-doorbell/python-ring-doorbell/tree/33bbd53a10238b34b4446d73017b9fbf1283ea2e) | commit `33bbd53a10238b34b4446d73017b9fbf1283ea2e` (2026-12-14), package version `0.11.2` in `pyproject.toml` | LGPL-3.0-or-later reference only | Independent Python corroboration of the signalling socket, message shapes, ICE forwarding, answer correction, ping/keepalive and speaker activation. Not copied or linked. |
| [Home Assistant Core Ring integration](https://github.com/home-assistant/core/tree/e02196aa4f5f659ce09145b82ffc1f0edb3c824e/homeassistant/components/ring) | commit `e02196aa4f5f659ce09145b82ffc1f0edb3c824e` (2026-12-15); `homeassistant/components/ring/manifest.json` line 39 pins `ring-doorbell==0.11.1` | Apache-2.0 | Production consumer of the Python Ring WebRTC signalling layer; explicitly models Ring live view as full-duplex WebRTC audio. |
| [stasel `WebRTC` `159.0.0`](https://github.com/stasel/WebRTC/tree/bd2581ba9b7303ce058fc29bf8b387736991a930) | packaging commit `bd2581ba9b7303ce058fc29bf8b387736991a930`; release artifact SHA-256 `34c3be7fbb40818e1f56215d58998811771692c8324d4583a1237ecc6fbaffa7` | BSD-3-Clause packaging scripts; WebRTC binary license/patent grant as below | Chosen binary candidate; exact-pin SwiftPM artifact inspected and compile-linked. |
| [upstream WebRTC M159](https://webrtc.googlesource.com/src/+/e4a7ca72d35873b589b3b5cb85bb016c60b2534d) | branch `branch-heads/8154`, commit `e4a7ca72d35873b589b3b5cb85bb016c60b2534d` | BSD-style `LICENSE` plus additional `PATENTS` grant; transitive third-party notices not fully audited | Exact source evidence for VideoToolbox H.264 decode, iPad mini 4 profile support, audio session and renderer APIs. |
| [LiveKit `webrtc-xcframework` `150.7871.10`](https://github.com/livekit/webrtc-xcframework/releases/tag/150.7871.10) | release artifact inspected by HTTP range/zip central directory; package checksum `8a521ec9ce843b143310c92260077717d3ddb4df82c21f3d99da92c455b7dd60` | WebRTC BSD-style license in artifact | Rejected alternative; used as size/platform comparison. |
| [`@eneris/push-receiver`](https://www.npmjs.com/package/@eneris/push-receiver/v/4.4.0) | npm `4.4.0` | MIT | JavaScript evidence for Android/FCM registration, MCS socket lifecycle, heartbeats and Ring payload decryption. |
| [`firebase-messaging`](https://pypi.org/project/firebase-messaging/0.4.0/) | PyPI `0.4.0` | MIT | Independent Python evidence for Android checkin/FCM registration, MCS framing and Web Push decryption. |
| [`http_ece`](https://pypi.org/project/http-ece/1.2.2/) | PyPI `1.2.2` | MIT | Legacy Web Push `aesgcm` reference and independent validator for the spike's synthetic vector. |
| [Apple platform documentation/specifications](https://support.apple.com/kb/SP725?locale=en_US) | iPad mini 4 technical specification `SP725`; WWDC 2014 session 513; current iOS app-life-cycle/backgrounding documentation | Apple documentation | Hardware-codec, iPad capability and foreground/background execution constraints. No live device test. |
| [iFixit iPad mini 4 teardown](https://www.ifixit.com/Teardown/iPad+Mini+4+Teardown/48891) | published 2015-09-17 | iFixit documentation | Physical confirmation of A8 plus 2 GB LPDDR3 RAM. |

Upstream repositories/packages were cloned or unpacked only under `/tmp` for inspection and are not committed here.

## 2. Short answer

The existing handoff statement “Ring realtime push/live view remains impossible under the no-server constraint” is too broad. Live view/two-way talk is **conditionally feasible entirely on the iPad**: community protocol evidence does not show any need for a HOMEos-operated server, the chosen WebRTC binary compiles/links for iOS 15 arm64, and the local API/SDP shape matches Ring's requirements. The remaining blockers are physical-device/runtime validation, packaging/legal work and Ring private-API fragility, not the no-server rule.

Realtime ding/motion ingestion is also technically implementable on-device through Ring's Android/FCM route, but only as a fragile foreground enhancement. It cannot provide dependable background or screen-off alerts because Ring does not send APNs pushes to the HOMEos app.

That distinction matters:

- **No HOMEos server/bridge is required by the live-view or foreground-push protocol evidence.**
- **A native WebRTC dependency is required.** HOMEos cannot realistically reimplement ICE/DTLS-SRTP/RTP/jitter/video decode/audio echo control from scratch.
- **Physical-device validation remains mandatory** for A8 throughput, thermals, memory, real Ring SDP/candidates, Ring Edge/E2EE variants and microphone/speaker behaviour.

## 3. Protocol evidence from `ring-client-api`

### 3.1 Two live-view paths exist

`ring-client-api` currently exposes two live-view paths:

1. A mature websocket/trickle-ICE path: `RingCamera.startLiveCall()` creates a `WebrtcConnection` and `StreamingSession` (`packages/ring-client-api/ring-camera.ts` lines 447-457).
2. A simpler REST SDP exchange: `RingCamera.createSimpleWebRtcSession()` returns `SimpleWebRtcSession` (`ring-camera.ts` lines 693-701). Its doc comment says it has “no backplane for trickle ICE” and is designed for a browser setting. `SimpleWebRtcSession` posts SDP to `https://api.ring.com/integrations/v1/liveview/start`, posts session end to `/end`, and PATCHes `/options` with `actions: ['turn_off_stealth_mode']` to activate the camera speaker (`streaming/simple-webrtc-session.ts` lines 5-7, 19-38, 40-50, 52-61).

The websocket path is the better native-client template because it supports trickle ICE, explicit session activation, ping/pong keepalive and close messages.

### 3.2 Signalling ticket and WebSocket endpoint

The websocket path begins with an authenticated Ring REST request:

- `POST https://prd-api-us.prd.rings.solutions/api/v1/clap/ticket/request/signalsocket`
- Implemented as `appApi('clap/ticket/request/signalsocket')` in `ring-camera.ts` lines 434-444; the `appApi` base is `https://prd-api-us.prd.rings.solutions/api/v1/` in `rest-client.ts` lines 53-57.
- The response contains `ticket` (`SocketTicketResponse`), passed into `WebrtcConnection` at `ring-camera.ts` line 444.

`WebrtcConnection` then connects to:

```text
wss://api.prod.signalling.ring.devices.a2z.com:443/ws?api_version=4.0&auth_type=ring_solutions&client_id=ring_site-<uuid>&token=<ticket>
```

Evidence: `streaming/webrtc-connection.ts` lines 48-55. The WebSocket must carry a `User-Agent: android:com.ringapp` header; the comment says the socket closes immediately without it, although the content does not seem to matter. Python independently uses the same endpoint and header in `ring_doorbell/const.py` lines 119-121 and `ring_doorbell/webrtcstream.py` lines 179-190.

These are Ring/Amazon-operated endpoints. No HOMEos endpoint participates.

### 3.3 Peer connection codec and track shape

`WeriftPeerConnection` configures these codecs in `streaming/peer-connection.ts` lines 52-90:

- audio: Opus, 48 kHz, 2 channels (`mimeType: 'audio/opus'`, lines 55-59);
- audio: PCMU, 8 kHz, 1 channel, payload type 0 (lines 60-65);
- video: H.264, 90 kHz clock, packetization-mode 1, `profile-level-id=640029`, level asymmetry allowed, with NACK/PLI/FIR/transport-cc feedback (lines 68-80);
- video retransmission: `video/rtx` (lines 81-84).

The configured ICE servers are Ring-relevant STUN servers only: three AWS Kinesis Video STUN hostnames on port 443 plus Google STUN servers (`peer-connection.ts` lines 15-24). No TURN server appears in this implementation.

Track direction is the key two-way-talk evidence:

- the audio transceiver is created with a real local `MediaStreamTrack` named `returnAudioTrack` and direction `sendrecv` (`peer-connection.ts` lines 47 and 91-93);
- the video transceiver is receive-only (`direction: 'recvonly'`, lines 94-96);
- incoming remote audio RTP is exposed through `onAudioRtp` when packets arrive on the audio track (lines 98-110);
- incoming video RTP is exposed through `onVideoRtp` (lines 112-123).

Thus Ring live view is not “receive video plus some proprietary side channel for talk”. It is one WebRTC peer connection whose audio m-line is send/receive and whose video m-line is receive-only from the client's perspective.

### 3.4 Offer, answer, trickle ICE and activation lifecycle

The websocket lifecycle in `streaming/webrtc-connection.ts` is:

1. Create an SDP offer and set it as the local description (`initiateCall`, lines 155-157; `createOffer` in `peer-connection.ts` lines 154-159).
2. Send a websocket message with method `live_view`, a client-generated `dialog_id`, the numeric `doorbot_id`, `stream_options: { audio_enabled: true, video_enabled: true }`, and the SDP offer (`webrtc-connection.ts` lines 158-166).
3. Ring sends `session_created` and/or `session_started`; the client records `session_id` and ignores later messages for other sessions (lines 171-190).
4. Local ICE candidates are trickled over the websocket as method `ice` with `doorbot_id`, candidate string in `ice`, and `mlineindex` (lines 140-151). They are delayed until the offer has been sent.
5. Ring sends method `sdp` with an answer. The client applies it with `setRemoteDescription` and emits `onCallAnswered` (lines 197-202).
6. Ring sends remote ICE candidates using the same `ice`/`mlineindex` shape; the client passes them into `addIceCandidate` (lines 203-208).
7. After answer, the client sends `activate_session` and then `stream_options` with audio/video enabled. The comment states `activate_session` is required to keep the stream alive beyond 70 seconds (lines 289-297).
8. The client sends a session `ping` every five seconds (lines 135-138) and replies `pong` to incoming `ping` (lines 209-213).
9. On close/error/terminal peer state, the client attempts a websocket `close` message with reason code 0, closes the socket and closes the peer connection (lines 310-330).

The Python implementation matches this lifecycle: ticket POST and offer send in `webrtcstream.py` lines 134-170, ICE forwarding in lines 210-235, answer handling/activation in lines 317-330, five-second pings in lines 281-299, session tracking in lines 441-451, and close handling in lines 331-343 and 391-419. Its fixture-level test verifies the exact `live_view`, `activate_session` and ICE JSON messages in `tests/test_webrtcstream.py` lines 21-87.

One interoperability detail: python-ring-doorbell deliberately fixes non-compliant answer directions. If the client's offer says `recvonly` for a media section, RFC 3264 requires the answer to be `sendonly` or inactive, but Ring may answer `sendrecv`; `force_correct_sdp_answer` rewrites that case (`webrtcstream.py` lines 345-363, with test coverage at `tests/test_webrtcstream.py` lines 124-132). HOMEos should first test whether Google WebRTC accepts Ring's answer as-is; if not, this exact normalization is a small local SDP transform, not a server function.

### 3.5 Return audio/two-way talk

In the Node implementation, return audio is injected as RTP packets into the send side of the same audio transceiver:

- `WebrtcConnection.sendAudioPacket` calls `this.pc.returnAudioTrack.writeRtp(rtp)` when using the werift peer connection (`streaming/webrtc-connection.ts` lines 275-287).
- `StreamingSession.transcodeReturnAudio` receives audio input, transcodes it with FFmpeg to either Opus stereo 48 kHz or PCMU mono 8 kHz depending on what Ring answered, outputs RTP to a local splitter, deserializes each outgoing RTP packet and calls `connection.sendAudioPacket` (`streaming/streaming-session.ts` lines 178-216).
- The choice of Opus versus PCMU is inferred by whether the answer SDP contains `opus/` (`streaming-session.ts` lines 57-59 and 78-90); comments at lines 115-116 say Ring answers with either Opus or PCMU.
- The separate public example explicitly starts a live call, invokes `transcodeReturnAudio`, and calls `activateCameraSpeaker()` so audio plays out of the camera speaker (`packages/examples/return-audio-example.ts` lines 26-38).

Activating the camera speaker is a signalling operation, not a separate media server: after the `camera_connected` notification, the websocket client sends `camera_options` with `stealth_mode: false` (`webrtc-connection.ts` lines 299-307). Python does the same when `camera_connected` arrives (`webrtcstream.py` lines 430-438).

For a native Apple WebRTC client, FFmpeg/RTP injection is not the right implementation. The equivalent is simpler and more idiomatic: attach a microphone-backed `RTCAudioTrack` as the send side of the audio transceiver and let the WebRTC audio device module capture, encode, packetize, encrypt and transmit Opus/PCMU. That still needs compile/runtime validation, but it is exactly the media architecture Google WebRTC is built for.

### 3.6 Home Assistant corroboration

Home Assistant's Ring integration now exposes live-view WebRTC directly through its camera platform:

- It registers a `live_view` camera entity for every Ring live-view device (`homeassistant/components/ring/camera.py` lines 55-62 and 86-91).
- For live streaming it sets `CameraEntityFeature.STREAM` (lines 126-127).
- Most importantly, the source comment states: “Ring live view sessions are full duplex: the camera plays the audio track the client sends on the WebRTC connection,” and sets `two_way_audio=True` (lines 128-132).
- `async_handle_async_webrtc_offer` forwards the client's SDP offer into `generate_async_webrtc_stream`, forwards Ring answers/candidates back to the WebRTC client, and uses no HA media relay for the live WebRTC path (lines 235-258).
- `async_on_webrtc_candidate` requires `sdp_m_line_index` and forwards frontend candidates to Ring (lines 261-275).
- Closing the frontend subscription closes the Ring WebRTC stream (lines 277-281); test coverage is at `tests/components/ring/test_camera.py` lines 530-641.

Home Assistant is still a server product, but this evidence does not mean Ring requires a server. HA's role there is only because the HA frontend/browser is the WebRTC client. The Ring-specific exchange it performs is exactly the client-side offer/answer/candidate exchange described above. In HOMEos, the iPad itself can occupy that client position.

### 3.7 What is not evidence

- No current `ts-ebml` use appears in the inspected `dgreif/ring` checkout. The media evidence is RTP/WebRTC, not EBML packaging. Earlier architectural notes that mention FFmpeg/HLS are about recording or convenience transcoding, not the minimal on-device playback path.
- `StreamingSession.startTranscoding` pipes incoming RTP into FFmpeg because Node/homebridge needs recording/HLS/HomeKit outputs (`streaming-session.ts` lines 92-176). This is an artifact of those hosts, not a protocol requirement. The protocol-level fact is that `WeriftPeerConnection` already terminates the WebRTC transport and emits decrypted RTP packets.
- `ring-mqtt`/Homebridge commonly add `go2rtc` or FFmpeg because they redistribute streams to other protocols. That is evidence of integration complexity, not evidence that Ring mandates a HOMEos-operated bridge.

## 4. Protocol conclusion

The protocol itself is compatible with the owner's constraint if “no server” means no HOMEos/self-operated server. Ring's cloud performs authentication and signalling; the iPad can be the WebRTC endpoint. Two-way audio is not a separate vendor-specific service: it is the send direction of the WebRTC audio track, plus a websocket/REST speaker-activation message.

No FFmpeg, HLS pipeline or transcoding server is protocol-required. A native WebRTC stack is precisely the component that performs ICE, DTLS-SRTP keying, SRTP encryption/decryption, jitter/playout handling, RTP depacketisation, H.264 decode, Opus/PCMU encode/decode, microphone capture and speaker output. FFmpeg in the Node/Homebridge examples is a host-integration convenience for recording and redistribution, not a Ring requirement.

The remaining feasibility question is therefore narrow and testable: can a BSD-licensed native WebRTC xcframework be embedded in an iPadOS 15 arm64 TrollStore IPA at acceptable size, expose the necessary Objective-C API surface, use hardware H.264 decode on A8, and capture microphone audio for the send direction without exhausting the 2 GB device? Sections 5 and 6 answer that with binary and compile evidence.

## 5. Framework feasibility evidence

### 5.1 Candidate distributions

| Candidate | Exact inspected artifact | iOS/arm64 evidence | Size evidence | Assessment |
|---|---|---|---|---|
| Google `GoogleWebRTC` CocoaPod `1.1.32000` | Last release March 2023; the documented version suffix is WebRTC commit position `32000` | The pod contains arm64 and its example says iOS 9, while historical CocoaPods issue evidence says post-`1.1.26989` binaries really required iOS 10. It is explicitly deprecated. | Not measured; rejected before download. | Rejected because it is deprecated, very old, and distributed through CocoaPods rather than this repository's exact-pin SwiftPM model. Using an obsolete security/network/media stack would add interop and vulnerability risk without any compensating benefit. |
| LiveKit `webrtc-xcframework` `150.7871.10` | `Package.swift` checksum `8a521ec9ce843b143310c92260077717d3ddb4df82c21f3d99da92c455b7dd60`; package claims iOS 13+ | HTTP-range inspection of the release zip extracted the `ios-arm64` member without downloading the whole zip: thin arm64, `LC_BUILD_VERSION` platform iOS/minos 13.0/sdk 26.0, no bitcode sections. It exports prefixed `LKRTC*` classes and references `VTDecompressionSessionCreate`, `VTCompressionSessionCreate`, `AVAudioSessionCategoryPlayAndRecord` and `AVAudioSessionModeVoiceChat`. | Release zip is 687,309,118 bytes because it embeds dSYMs for every platform. The iOS device framework member itself is 12,348,036 bytes uncompressed and 5,702,960 bytes zip-compressed. | Technically plausible but rejected for this spike. The huge SwiftPM download is unacceptable on the storage-constrained build machine, the release is older (M150) than stasel M159, and symbol prefixing would make integration less conventional. Its xcframework `LICENSE` is the same BSD-style WebRTC text. |
| stasel `WebRTC` `159.0.0` | SwiftPM binary target checksum `34c3be7fbb40818e1f56215d58998811771692c8324d4583a1237ecc6fbaffa7`; packaging revision `bd2581ba9b7303ce058fc29bf8b387736991a930`; release metadata says WebRTC branch `branch-heads/8154`, upstream commit `e4a7ca72d35873b589b3b5cb85bb016c60b2534d` | The `ios-arm64/WebRTC.framework/WebRTC` slice is thin arm64, 12,507,624 bytes, `LC_BUILD_VERSION` platform iOS/minos 12.0/sdk 26.5, has no `__LLVM`/bitcode sections, and is initially unsigned. The compile probe executable targets minos 15.0 and links `@rpath/WebRTC.framework/WebRTC`. | Release zip is 46,324,141 bytes for all macOS/iOS/simulator slices. Only the 12.7 MB uncompressed iOS device framework would ship. A deflate measurement of the device binary was 5,775,099 bytes; a synthetic signed probe IPA containing that framework and a small executable was 5,947,042 bytes total. Expect roughly a 6 MB IPA increase, not the 44 MiB download size. | Best current candidate. It is recent, unmodified upstream WebRTC according to the public build workflow, directly consumable as an exact-pin SwiftPM binary target, exposes unprefixed `RTC*` APIs, and compiled/linked for iOS 15 arm64 in the isolated spike. |

The stasel package metadata is inconsistent in a harmless way: `Package.swift` still says iOS 10/macOS 10.11, the podspec and README say iOS 15/macOS 12, and the actual device binary is minos 12.0. None of those values blocks an iPadOS 15 app. The relevant hard evidence is the Mach-O minimum and the successful iOS 15-targeted compile/link.

Building WebRTC directly from upstream source remains the highest-provenance alternative, but it was not necessary for this spike: it requires the Chromium `depot_tools`/`gclient` checkout machinery and a very large source/build tree, while the stasel workflow and build script are public and check out the exact upstream branch before compiling. If the project productionises WebRTC, it can later choose between trusting the pinned stasel artifact or paying the one-time cost of a reproducible in-house build.

### 5.2 H.264, hardware decode, audio capture and rendering evidence

The M159 iOS binary exports/imports the needed native objects and platform symbols:

- exported Objective-C classes include `RTCPeerConnectionFactory`, `RTCDefaultVideoDecoderFactory`, `RTCVideoDecoderH264`, `RTCCameraVideoCapturer` and `RTCAudioSession`;
- undefined symbols include `VTDecompressionSessionCreate`, `VTCompressionSessionCreate`, `AVAudioSessionCategoryPlayAndRecord`, `AVAudioSessionModeVoiceChat` and `AudioComponentInstanceNew`;
- its linked framework list includes VideoToolbox, AVFoundation, CoreMedia, CoreVideo, AudioToolbox, CoreAudio, Metal, MetalKit, Network, UIKit and Security.

Exact upstream source at the stasel M159 commit confirms what those symbols mean:

- `sdk/objc/components/video_codec/RTCVideoDecoderH264.mm` imports VideoToolbox (line 16), creates a `VTDecompressionSessionRef` member (line 83), submits compressed frames with `VTDecompressionSessionDecodeFrame` (lines 183-188), creates the session with `VTDecompressionSessionCreate` (lines 268-274), marks it real-time on iOS (lines 285-291), and reports implementation name `VideoToolbox` (lines 318-320).
- `sdk/objc/components/video_codec/UIDevice+H264Profile.mm` explicitly lists iPad mini 4 machine identifiers `iPad5,1` and `iPad5,2` as H.264 High Profile Level 4.1 devices (lines 280-283). The Ring integration's configured H.264 `profile-level-id=640029` is also High Profile Level 4.1. Unknown iPads also fall back to High/4.1 (lines 319-323).
- Apple's iPad mini 4 technical specifications list H.264 video up to 4K/30 fps High Profile Level 4.2 for file playback, and Apple's WWDC 2014 VideoToolbox session states that on iOS AVKit, AVFoundation and VideoToolbox all use hardware codecs. This is strong evidence that the A8 is not being asked to software-decode ordinary H.264 live video.
- `RTCMTLVideoView.h` is available since iOS 9 and is a thin Metal/`MTKView` wrapper implementing `RTCVideoRenderer` (lines 19-28). A production HOMEos view can bridge it into SwiftUI with `UIViewRepresentable` rather than copying frames through CPU code.
- `RTCAudioSession.h` wraps AVAudioSession coordination and documents WebRTC's automatic VoIP audio-unit playback/recording lifecycle (notably lines 27-31 and 152-171). The exact-upstream `sdk/objc/native/src/audio/audio_device_ios.h` lines 42-45 say the iOS device module implements full-duplex audio with Apple's Voice-Processing I/O unit, whose features include echo cancellation and automatic gain control. The spike compiles a `.playAndRecord`/`.voiceChat` configuration. This is good architecture evidence, but a production integration still needs `NSMicrophoneUsageDescription`, user consent, interruption/route handling and subjective echo/latency measurement on the iPad and camera.

This is strong compile/source evidence, but it is not proof of achieved hardware decode on the physical iPad. VideoToolbox can fall back or fail at runtime, Ring can choose different stream parameters, and rendering copies depend on the final UI path. Those remain device measurements.

HEVC is an explicit exclusion. The stasel distribution states that H.265/HEVC SDP negotiation and RTP packetization are compiled but no Apple HEVC encoder or decoder is shipped; the binary inspection likewise showed H.265 parser/packetizer strings but no exported ObjC H.265 encoder/decoder classes. `ring-client-api` configures only H.264 in its client offer, while its changelog says the unified streaming API should also allow cameras using HEVC to stream. Whether Ring cloud/edge adapts or transcodes such streams for H.264-only clients is unresolved source-level evidence. The spike therefore supports H.264 Ring streams only; each target camera model/firmware must be inspected during live validation.

### 5.3 Licence and distribution consequences

`docs/licenses.md` lines 26-34 now record the exact licensing evidence. The important points are:

- stasel packaging scripts are BSD-3-Clause;
- the xcframework contains the WebRTC project BSD-style license at `WebRTC.xcframework/LICENSE`;
- the exact upstream M159 license and additional patent grant are at commit `e4a7ca72d35873b589b3b5cb85bb016c60b2534d` in `LICENSE` and `PATENTS`;
- the artifact does **not** include a complete third-party notice bundle even though the binary contains BoringSSL, libsrtp, libvpx, Opus, Abseil and AV1-library strings. Before any real HOMEos IPA ships WebRTC, the project must perform a complete attribution audit of the upstream `third_party` tree and decide how codec patent risk (especially H.264) is handled. This spike did not do that legal/distribution review.

### 5.4 TrollStore/IPA packaging consequences

The current `scripts/build-unsigned-ipa.sh` only ad-hoc signs `HOMEos.app` because HOMEos currently embeds no third-party dynamic framework. If WebRTC is integrated, packaging must embed `WebRTC.framework` under `Payload/HOMEos.app/Frameworks`, ad-hoc sign the nested framework before signing the outer app, then verify both signatures.

A scratch packaging-shape experiment using the iOS spike binary and framework demonstrated the mechanics:

- upstream `WebRTC.framework` starts unsigned;
- after `codesign --force --sign - --timestamp=none`, `codesign -dv` reports `Signature=adhoc` for the framework;
- after signing the synthetic outer app likewise, `codesign --verify --strict` passes for the framework, `codesign --verify --strict` passes for the app, and `codesign --verify --deep --strict` passes for the whole bundle;
- the synthetic IPA is 5,947,042 bytes.

One nuance found in the scratch shape: a raw SwiftPM executable had only `@loader_path` in its rpath, so the experiment explicitly added `@executable_path/Frameworks`. A real Xcode app target normally receives the correct embedded-framework rpath automatically. The scratch experiment validates signing/packaging mechanics, not runtime loading on iPadOS 15/TrollStore. Physical installation must still verify that dyld accepts the nested ad-hoc framework under the target TrollStore build.

### 5.5 A8/2 GB expectations

The iPad mini 4 has an A8 and 2 GB LPDDR3 RAM (physically identified in the iFixit teardown). Expectations should be neither categorical nor falsely precise:

- Video decode is likely hardware-backed for Ring's H.264 High/4.1 shape, so the A8 CPU should not carry full H.264 decode cost.
- A 1280x720 NV12 frame is about 1.32 MiB uncompressed and a 1920x1080 NV12 frame about 2.97 MiB. Even a small decoder/reference/render queue can therefore cost tens of MB. The WebRTC binary itself is about 12 MB uncompressed, though not all of it becomes dirty resident memory.
- SRTP/ICE/network threads, Opus/PCMU audio, echo control and UI composition are real CPU/battery costs but are modest compared with software H.264 decode. One active stream is plausible; several simultaneous live tiles are not a good initial target on this hardware.
- Thermal/battery behaviour on an old always-on iPad is unknown. Sustained WebRTC plus a bright display may be thermally significant even if frame decode is hardware-backed.

The physical acceptance test should log at least: ICE/DTLS connection success and time-to-first-frame, negotiated codec/profile/resolution/frame rate, process CPU, resident memory, thermal state, packet loss/jitter, audio round-trip quality/latency, echo cancellation behaviour, 10-30 minute stability and recovery after Wi-Fi interruption. If hardware decode is not actually used or memory pressure appears, the correct decision is to disable video rather than ship a hidden software-decode path.

## 6. Compile/link spike

### 6.1 Artifact and isolation

The compile-level spike is committed at `Spikes/RingWebRTC/` and is completely isolated from the main app/package. It has its own `Package.swift`, exact-pins `https://github.com/stasel/WebRTC.git` to `159.0.0` (`Spikes/RingWebRTC/Package.swift` lines 14-16), and does not modify the root `Package.swift`, app targets or Ring integration. Build output is ignored through `Spikes/.gitignore`.

`Spikes/RingWebRTC/scripts/probe.sh` reproduces the local macOS probe/tests and the iOS arm64 compile/link probe. It contacts package/binary hosts only for dependency resolution; it does not contact Ring or Google FCM endpoints.

### 6.2 API surface proven by compilation

`Spikes/RingWebRTC/Sources/RingWebRTCSpike/RingWebRTCSpike.swift` compiles the required native surface:

- Ring signalling ticket POST and websocket URL/request construction, including the required `android:com.ringapp` User-Agent on an unstarted iOS 15-compatible `URLSessionWebSocketTask` (lines 57-100);
- Ring-style STUN server configuration and Unified Plan/balanced-BUNDLE/RTCP-mux configuration (lines 44-55 and 102-118);
- `RTCPeerConnectionFactory` with default encoder/decoder factories (lines 120-126);
- audio/video RTP capability inspection (lines 128-152);
- peer connection construction with a delegate (lines 154-168);
- a real local `RTCAudioTrack` added in a `sendrecv` audio transceiver, and a `recvonly` video transceiver (lines 175-189);
- iOS `.playAndRecord`/`.voiceChat` audio-session configuration (lines 206-217);
- `RTCMTLVideoView` construction on iOS (lines 219-225);
- offer creation, local-offer installation, remote-answer installation and remote ICE-candidate addition (lines 275-326);
- attaching an `RTCVideoRenderer` to the remote `RTCVideoTrack` (lines 328-334).

The probe therefore covers the API pieces needed by the Ring websocket exchange: ticket/websocket request construction with the required User-Agent, local SDP offer, remote SDP answer, trickled ICE in both directions, full-duplex audio track plumbing, remote video rendering, microphone play/record mode and Metal display. It does not open a microphone, camera, Ring account, network socket or real media session, so header transmission is proven only as a local `URLRequest`/`URLSessionWebSocketTask` property.

One useful conversion detail is established by source inspection: Objective-C `RTCIceCandidate.sdp` comes from native `IceCandidate::ToString()`, which serializes a candidate attribute beginning with `candidate:`; the native parser likewise expects that prefix. Ring/browser messages use the same shape. Production code should forward the `.sdp` string as the websocket `ice` value without stripping the prefix, while separately forwarding `sdpMLineIndex` as `mlineindex`.

### 6.3 Positive local runtime evidence on macOS

`swift test` in `Spikes/RingWebRTC` passes all three tests. Running `.build/debug/ring-webrtc-offer-probe` exits 0 and prints `RING_WEBRTC_OFFER_PROBE: PASS` with these relevant capabilities/checks:

- audio capabilities include `audio/opus 48000/2` and `audio/PCMU 8000/1`;
- video capabilities include H.264 with packetization-mode 1 and level asymmetry;
- the peer connection is created successfully;
- audio transceiver direction is `sendrecv`; video is `recvonly`; a local audio track exists;
- a renderer can attach to the receiver video track object;
- generated/set-local SDP contains `a=group:BUNDLE 0 1`, DTLS-SRTP fingerprint, ICE credentials, `a=rtcp-mux`, audio `a=sendrecv` with Opus/PCMU, and video `a=recvonly` with H.264.

The macOS probe's H.264 profile lines were Level 3.1 variants because the non-device fallback is conservative. The exact upstream device table in section 5.2, not the macOS output, is the relevant evidence for iPad mini 4 and says High/4.1.

### 6.4 Positive iOS 15 arm64 compile/link evidence

The isolated package builds successfully with:

```sh
swift build --triple arm64-apple-ios \
  --sdk /Applications/Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS26.2.sdk \
  --build-path .build-ios-compile
```

The resulting `ring-webrtc-offer-probe` is a thin arm64 Mach-O executable with `LC_BUILD_VERSION` platform iOS, `minos 15.0`, sdk 26.2. `otool -L` shows `@rpath/WebRTC.framework/WebRTC` as its first dependency. The copied framework is thin arm64 and about 12 MiB. The linker warning about using a macOS sysroot while targeting iPhone is a known SwiftPM cross-build artifact in this invocation; the produced load commands and link line are nevertheless correct iOS evidence. This is compile/link proof only; the binary was not executed on the iPad.

### 6.5 BUNDLE-policy interoperability

`ring-client-api`'s werift peer sets `bundlePolicy: 'disable'`, while Google WebRTC exposes only balanced/max-compat/max-bundle policies. That initially looked like a compatibility risk. The spike uses `.balanced`, the default browser WebRTC policy, and still produces a standards-normal `a=group:BUNDLE 0 1`/RTCP-mux offer.

The evidence now suggests this is not a blocker. Home Assistant forwards ordinary browser-generated WebRTC offers into the same Ring websocket API, and mainstream browsers are BUNDLE/RTCP-mux implementations even when their default gathering policy is balanced rather than max-bundle. Ring also offers a browser-oriented simple WebRTC path. Therefore Ring cannot require the nonstandard no-BUNDLE shape produced by werift; werift's setting is best explained as a library implementation choice. Physical validation should still inspect the actual answer, candidate `mlineindex` values and transport selection. If Ring mishandles balanced BUNDLE in a particular firmware path, max-compat or max-bundle can be tested, but no evidence currently demands reimplementing transport policy outside Google WebRTC.

## 7. Motion/ding foreground alerts without a server

### 7.1 Ring/FCM protocol evidence

Realtime Ring ding/motion notifications are not APNs pushes to HOMEos and cannot become APNs pushes merely because HOMEos wants them. APNs device tokens are scoped to the receiving app's bundle/topic; Ring's backend exposes no way to register a HOMEos APNs token, and Ring cannot use its own app's APNs identity for an unrelated HOMEos bundle. PushKit does not solve that because Ring is the sender and does not offer a HOMEos-specific push target.

The community implementations instead impersonate an Android-style Firebase Cloud Messaging receiver:

- `ring-client-api` constructs `PushReceiver` with Ring's Android Firebase API key/project/sender/app ID (`packages/ring-client-api/api.ts` lines 256-262), stores/reuses credentials, PATCHes `https://api.ring.com/clients_api/device` with metadata `pn_service: 'fcm'`, `os: 'android'` and the FCM token (lines 323-345), then calls each camera's `subscribe` and `motions_subscribe` endpoints (lines 351-360).
- The camera subscription endpoints are simple POSTs to `https://api.ring.com/clients_api/doorbots/<id>/subscribe` and `.../motions_subscribe` (`ring-camera.ts` lines 703-721).
- `python-ring-doorbell` independently does the same in `ring_doorbell/listen/eventlistener.py`: FCM config at lines 259-272, Ring device PATCH with `pn_service: fcm`, `os: android` and token at lines 111-144, receiver maintenance at lines 303-334.
- The Firebase project/sender/app constants are in `ring_doorbell/const.py` lines 78-81, and Ring notification category mappings are lines 219-237.
- Both receivers open a persistent TLS/TCP connection to `mtalk.google.com:5228`, speak Google's MCS protobuf framing, send login/heartbeats and decrypt data messages. `@eneris/push-receiver` 4.4.0 shows this directly in `dist/client.js`: TLS connect at lines 102-123, heartbeat at lines 232-243 and 265-302, login at lines 304-340, data handling at lines 341-412. `firebase-messaging` 0.4.0 shows the same in `fcmpushclient.py` lines 596-609 and its constants in `const.py`.
- Ring payloads are encrypted Web Push `aesgcm` records. Both implementations use P-256 ECDH, an auth secret, HKDF and AES-GCM. `@eneris/push-receiver` parses `crypto-key`/`encryption` headers and decrypts in `dist/utils/decrypt.js` lines 21-45; `http_ece` 1.2.2 documents/implements the exact legacy derivation in `http_ece/__init__.py` lines 34-161.
- Ring v2 event payload shape is documented by `ring-types.ts` lines 1026-1092: categories include `com.ring.pn.live-event.ding` and `.motion`, with device ID/kind/name, ding ID/time/subtype and optional snapshot metadata. Synthetic upstream fixtures corroborate that shape.

No HOMEos server is inherent here either: the iPad itself can perform the HTTPS registration, Ring subscription PATCH/POSTs and persistent TLS connection. The only external services are Ring's cloud and Google's FCM infrastructure chosen by Ring.

### 7.2 Native compile evidence for the hard parts

A second isolated spike is committed at `Spikes/RingPush/`. It has no third-party dependencies and does not contact Google or Ring. It proves three implementation risks are tractable with iOS 15 system APIs:

1. `Spikes/RingPush/Sources/RingPushSpike/WebPushAesGcm.swift` implements legacy Web Push aesgcm decryption using CryptoKit: order-independent `crypto-key`/`encryption` header parsing at lines 31-73, P-256 key agreement at lines 87-90, auth-secret and P-256 context/key/nonce derivation at lines 92-125, exact-stride truncation rejection and per-record AES-GCM opening at lines 127-156, and legacy padding removal at lines 178-194. Cross-language vectors using throwaway keys decrypt byte-for-byte to the expected Ring-like motion JSON in both the Swift implementation and Python `http_ece` 1.2.2, including an eight-record vector that proves record-nonce progression.
2. `Spikes/RingPush/Sources/RingPushSpike/ProtobufWire.swift` implements the small proto2 wire subset needed for Android checkin, MCS login, heartbeat and data-message parsing without adding a protobuf dependency.
3. `Spikes/RingPush/Sources/RingPushSpike/FCMMessages.swift` encodes/decodes the relevant message shapes without blending upstream dialects: the explicit `@eneris/push-receiver` and `firebase-messaging` checkin/login shape selectors are lines 25-41, Android checkin is lines 74-137, login is lines 139-183, framing and data messages are lines 186-257, and the unstarted Network-framework TLS connection to `mtalk.google.com:5228` is lines 259-272.

The macOS probe exits 0 with `RING_PUSH_PROTOCOL_SPIKE: PASS`; all seven Swift tests pass. Several are not mere self-round-trips: `Spikes/RingPush/Tests/RingPushSpikeTests/RingPushSpikeTests.swift` compares exact Android-checkin and MCS-login bytes against independent serializations generated from the upstream JavaScript/Python protobuf artifacts, and decrypts independently generated single-record and multi-record Web Push ciphertexts. The relevant `.proto` files are byte-identical between `firebase-messaging` versions 0.4.0 and 0.4.4, so the goldens validate field numbers, wire types, explicit default booleans and nested message placement rather than just internal consistency. The same package builds as an iOS arm64 executable whose `LC_BUILD_VERSION` is platform iOS, `minos 15.0`, sdk 26.2. That is positive compile/crypto/framing evidence, not evidence that Google or Ring accepted a real registration.

The spike deliberately does **not** implement the full client. Still missing are the real Android-checkin/GCM-register/Firebase-installations HTTP sequence, Web Push key generation and Keychain persistence, the incremental MCS byte-stream parser, login response/selective-ack handling, heartbeat timers and reconnect backoff, payload demuxing/decryption in the live socket path, Ring camera subscription lifecycle, and foreground/background state integration. Those are ordinary engineering work but materially larger than the WebRTC signalling adapter.

### 7.3 Realistic feasibility verdict for alerts

Foreground realtime alerts are **conditionally feasible** without a server:

- technically implementable in native Swift with URLSession, Network.framework, CryptoKit and the committed wire subset;
- no HOMEos-operated relay is needed;
- Ring subscription endpoints and community payload mappings are clear;
- but the FCM/MCS registration path is reverse-engineered and uses Ring's Android Firebase identity, so it is fragile, can break without notice, and must be treated as an optional enhancement rather than a guaranteed contract;
- it is also a terms-of-service/abuse-review decision, not merely a technical dependency, because the design intentionally presents Android-style metadata instead of a first-party HOMEos push identity.

Background realtime alerts remain **not feasible as a dependable HOMEos feature**. Apple's documented model suspends ordinary background apps; suspended apps do not execute and socket connections can be torn down. Ring will not send APNs pushes to the HOMEos bundle, so there is no vendor-supported wakeup path. TrollStore background tricks or audio/VoIP abuse would be unreliable, power-hungry and outside the product's honest baseline. A wall-mounted iPad with HOMEos foreground and Auto-Lock disabled can plausibly receive realtime alerts; a locked/backgrounded iPad cannot be promised them.

The correct fallback is unchanged: poll Ring event/history state at an explicitly eventual-consistency interval, show notification state only while the foreground socket is actually connected, and never label polling as realtime push.

## 8. Verdict

### 8.1 Live view and two-way talk

**Conditional yes.** The evidence overturns the previous categorical “impossible under the no-server constraint” claim. Ring live view/two-way talk does not require a HOMEos-operated server or media bridge. The iPad can be the WebRTC endpoint while Ring-operated HTTPS/WebSocket services perform authentication and signalling.

The feasibility chain is now strong but incomplete:

- protocol shape is independently corroborated and includes full-duplex audio on the same peer connection;
- Home Assistant explicitly treats Ring live view as full-duplex WebRTC audio;
- stasel WebRTC M159 supplies the required native APIs and codecs;
- the isolated spike compiles and links them for iOS 15 arm64 and locally generates the correct sendrecv-audio/recvonly-video/H.264/Opus/PCMU SDP shape;
- the exact upstream WebRTC source uses VideoToolbox H.264 decode and explicitly recognises iPad mini 4 as H.264 High/4.1;
- packaging/signing mechanics are straightforward, with roughly a 6 MB IPA-size increase.

Therefore the appropriate project decision is not “impossible”; it is **implement a hidden experimental native integration and validate on the physical iPad before exposing it as supported**. The largest unresolved risks are real-device performance/memory/thermal behaviour, Ring-specific SDP/ICE/NAT behaviour on the actual network (the reference client configures STUN but no client-side TURN), model/firmware/E2EE/Ring Edge differences, dynamic-framework loading under the exact TrollStore installation, audio echo/routing, undocumented-API/terms-of-service exposure, and codec/third-party legal/notice review.

### 8.2 Motion/ding alerts

**Foreground-only conditional yes; background realtime no.** Native FCM/MCS alert reception is implementable without a HOMEos server and the hardest cryptography/framing pieces now have positive compile/test evidence. It should nevertheless be treated as fragile optional functionality because it depends on reverse-engineered Android/Firebase registration. When HOMEos is backgrounded or the iPad sleeps, realtime alerts cannot be promised because Ring does not send APNs to HOMEos.

### 8.3 Truthful fallback subset

If physical validation fails, HOMEos should ship/keep only the truthful subset:

- existing Ring device state, snapshots/history/event polling with clear freshness intervals;
- optional foreground alert socket only if it is reliable in testing, clearly labelled foreground-only;
- optionally attempt an audio-only live-call mode with `video_enabled` disabled if Ring accepts it, but do not promise that mode before live evidence;
- no fake “live” UI, no hidden server bridge, and no software-decoding video path that makes the A8 unstable.

### 8.4 Recommended next implementation gate

Before merging any user-visible live-view feature:

1. Add WebRTC only behind an experimental feature flag, preserving the exact pin and completing the third-party licence/notice audit.
2. Update IPA packaging for nested-framework embedding/signing and verify physical TrollStore launch on iPadOS 15.
3. Build a diagnostics-first live-call prototype that logs SDP/candidates/codec/resolution/CPU/memory/thermal/audio state.
4. Validate one real camera stream for at least 10-30 minutes, including microphone permission, speaker activation, echo, network loss/recovery and stream close.
5. Only then decide whether to expose a user-facing live/talk control. Do not change the current conservative frontend contract based solely on this compile spike.

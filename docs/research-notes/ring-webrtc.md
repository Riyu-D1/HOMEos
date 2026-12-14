# Ring WebRTC live view and two-way talk feasibility spike

Last updated: 2026-12-14

This note is an evidence spike for one question: can HOMEos show Ring live view and support two-way talk entirely on the iPad, with no HOMEos-operated server or bridge, using only Ring's own cloud services for authentication/signalling?

It is not live-device evidence. Per the project safety rule, no real Ring account or device was contacted for this spike. The protocol evidence below is source-level evidence from current community implementations plus compile/binary inspection of candidate iOS WebRTC frameworks.

## 1. Evidence sources

| Source | Exact inspected revision/version | Licence | Role in this note |
|---|---|---|---|
| `dgreif/ring` (`ring-client-api` 15.0.0) | commit `7e3264bee8614a03952829666d8ebd8b0abbbbf0` (2026-12-12) | MIT | Primary implementation evidence for the unofficial Ring WebRTC signalling protocol, codec choices, RTP/media direction and session lifecycle. |
| `python-ring-doorbell/python-ring-doorbell` | commit `33bbd53a10238b34b4446d73017b9fbf1283ea2e` (2026-12-14), package version `0.11.2` in `pyproject.toml` | LGPL-3.0-or-later reference only | Independent Python corroboration of the signalling socket, message shapes, ICE forwarding, answer correction, ping/keepalive and speaker activation. Not copied or linked. |
| Home Assistant Core Ring integration | commit `e02196aa4f5f659ce09145b82ffc1f0edb3c824e` (2026-12-15); `homeassistant/components/ring/manifest.json` line 39 pins `ring-doorbell==0.11.1` | Apache-2.0 | Production consumer of the Python Ring WebRTC signalling layer; explicitly models Ring live view as full-duplex WebRTC audio. |

Upstream repositories were cloned only under `/tmp` for inspection and are not committed here.

## 2. Short answer so far

The existing handoff statement “Ring realtime push/live view remains impossible under the no-server constraint” is too broad. The live-view evidence does **not** show any need for a server operated by HOMEos. Both current community implementations establish a client-side WebRTC peer connection and use Ring-operated HTTPS/WebSocket endpoints only for signalling. The hard problem is not the no-server rule; it is embedding and validating a native WebRTC media stack on iPadOS 15/A8.

That distinction matters:

- **No HOMEos server/bridge is required by the protocol evidence.**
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

## 4. Preliminary protocol conclusion

The protocol itself is compatible with the owner's constraint if “no server” means no HOMEos/self-operated server. Ring's cloud performs authentication and signalling; the iPad can be the WebRTC endpoint. Two-way audio is not a separate vendor-specific service: it is the send direction of the WebRTC audio track, plus a websocket/REST speaker-activation message.

The remaining feasibility question is therefore narrow and testable: can a BSD-licensed native WebRTC xcframework be embedded in an iPadOS 15 arm64 TrollStore IPA at acceptable size, expose the necessary Objective-C API surface, use hardware H.264 decode on A8, and capture microphone audio for the send direction without exhausting the 2 GB device? Sections below will answer that with binary and compile evidence.

## 5. Framework feasibility evidence

_To be completed: stasel/WebRTC and LiveKit xcframework platform support, licence, binary size, arm64 slices, hardware decode symbols and TrollStore packaging consequences._

## 6. Compile/link spike

_To be completed: scratch SwiftPM spike, kept outside the main app integration._

## 7. Motion/ding foreground alerts without a server

_To be completed: FCM/push-receiver evidence and iOS foreground/background behaviour._

## 8. Verdict

_To be completed after the framework and compile spike evidence is recorded._

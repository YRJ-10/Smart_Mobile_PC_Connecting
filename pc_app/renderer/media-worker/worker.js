import { SystemAudioCapture } from "./system-audio-capture.js";
import { ScreenVideoCapture } from "./screen-video-capture.js";
import { applyAudioPacketTime } from "./sdp.js";

const bridge = window.smartMpcMediaWorker;
const sessions = new Map();
const systemAudio = new SystemAudioCapture({
  onSourceEnded(sessionIds) {
    for (const sessionId of sessionIds) {
      bridge.sendEvent({
        type: "worker-error",
        session_id: sessionId,
        error: "Windows system audio capture ended unexpectedly"
      });
    }
  }
});
const screenVideo = new ScreenVideoCapture({
  onSourceEnded(sessionIds) {
    for (const sessionId of sessionIds) {
      bridge.sendEvent({
        type: "worker-error",
        session_id: sessionId,
        error: "Primary display capture ended unexpectedly"
      });
    }
  }
});

bridge.onCommand(async (command) => {
  try {
    if (command.type === "session-open") {
      await openSession(command.session);
      return;
    }
    if (command.type === "signal") {
      await handleSignal(command.session_id, command.signal);
      return;
    }
    if (command.type === "session-close") {
      closeSession(command.session_id);
      return;
    }
    if (command.type === "shutdown") {
      for (const sessionId of [...sessions.keys()]) closeSession(sessionId);
      systemAudio.stop();
      screenVideo.stop();
      bridge.sendEvent({ type: "worker-stopped" });
      return;
    }
    throw new Error(`Unsupported media worker command: ${command.type}`);
  } catch (error) {
    const sessionId = String(command.session_id ?? command.session?.session_id ?? "");
    if (sessionId && sessions.has(sessionId)) closeSession(sessionId);
    bridge.sendEvent({
      type: "worker-error",
      session_id: sessionId,
      error: error.message
    });
  }
});

async function openSession(session) {
  const sessionId = String(session.session_id ?? "");
  if (!sessionId || sessions.has(sessionId)) return;

  const peer = new RTCPeerConnection({ iceServers: [] });
  peer.onicecandidate = (event) => {
    bridge.sendEvent({
      type: "server-signal",
      session_id: sessionId,
      signal: event.candidate
        ? {
            kind: "ice-candidate",
            candidate: event.candidate.candidate,
            sdp_mid: event.candidate.sdpMid,
            sdp_mline_index: event.candidate.sdpMLineIndex
          }
        : { kind: "ice-complete" }
    });
  };
  peer.onconnectionstatechange = () => {
    bridge.sendEvent({
      type: "session-state",
      session_id: sessionId,
      state: peer.connectionState
    });
  };

  sessions.set(sessionId, {
    peer,
    tracks: session.tracks,
    displayId: session.display_id ? String(session.display_id) : null,
    audioTrack: null,
    videoTrack: null,
    videoStream: null,
    videoSender: null,
    videoEncoding: null,
    closed: false,
    remoteDescriptionSet: false,
    pendingCandidates: []
  });
  bridge.sendEvent({ type: "session-opened", session_id: sessionId });
}

async function handleSignal(sessionId, signal) {
  const session = sessions.get(sessionId);
  if (!session) throw new Error("Media session is not open in worker");

  if (signal.kind === "offer") {
    await session.peer.setRemoteDescription({ type: "offer", sdp: signal.sdp });
    if (!isActiveSession(sessionId, session)) return;
    session.remoteDescriptionSet = true;
    for (const candidate of session.pendingCandidates) {
      await session.peer.addIceCandidate(candidate);
    }
    session.pendingCandidates.length = 0;
    if (session.tracks.audio) {
      const attached = await attachSystemAudio(sessionId, session);
      if (!attached) return;
    }
    if (session.tracks.video) {
      const attached = await attachScreenVideo(sessionId, session);
      if (!attached) return;
    }
    if (!isActiveSession(sessionId, session)) return;
    const answer = await session.peer.createAnswer();
    const localAnswer = session.tracks.audio
      ? {
          type: answer.type,
          sdp: applyAudioPacketTime(answer.sdp, 10)
        }
      : answer;
    await session.peer.setLocalDescription(localAnswer);
    if (!isActiveSession(sessionId, session)) return;
    if (session.videoTrack && session.videoSender) {
      session.videoEncoding = await configureVideoSender(
        session.videoSender,
        session.videoTrack
      );
      bridge.sendEvent({
        type: "video-capture-state",
        session_id: sessionId,
        state: currentVideoState()
      });
    }
    bridge.sendEvent({
      type: "server-signal",
      session_id: sessionId,
      signal: { kind: "answer", sdp: session.peer.localDescription.sdp }
    });
    return;
  }
  if (signal.kind === "ice-candidate") {
    const candidate = {
      candidate: signal.candidate,
      sdpMid: signal.sdp_mid,
      sdpMLineIndex: signal.sdp_mline_index
    };
    if (session.remoteDescriptionSet) {
      await session.peer.addIceCandidate(candidate);
    } else {
      session.pendingCandidates.push(candidate);
    }
    return;
  }
  if (signal.kind === "ice-complete") {
    if (session.remoteDescriptionSet) await session.peer.addIceCandidate(null);
    else session.pendingCandidates.push(null);
    return;
  }
  throw new Error(`Unsupported client signal: ${signal.kind}`);
}

function closeSession(sessionId) {
  const session = sessions.get(sessionId);
  if (!session) return;
  session.closed = true;
  session.peer.onicecandidate = null;
  session.peer.onconnectionstatechange = null;
  session.peer.close();
  systemAudio.release(sessionId);
  screenVideo.release(sessionId);
  session.audioTrack = null;
  session.videoTrack = null;
  session.videoStream = null;
  session.videoSender = null;
  session.videoEncoding = null;
  sessions.delete(sessionId);
  bridge.sendEvent({
    type: "audio-capture-state",
    session_id: sessionId,
    state: systemAudio.state()
  });
  bridge.sendEvent({
    type: "video-capture-state",
    session_id: sessionId,
    state: currentVideoState()
  });
  bridge.sendEvent({ type: "session-closed", session_id: sessionId });
}

async function attachSystemAudio(sessionId, session) {
  const transceiver = session.peer.getTransceivers().find((value) => (
    value.receiver.track.kind === "audio"
  ));
  if (!transceiver) throw new Error("Android offer has no audio transceiver");

  const track = await systemAudio.acquire(sessionId);
  if (!isActiveSession(sessionId, session)) {
    systemAudio.release(sessionId);
    return false;
  }
  session.audioTrack = track;
  await transceiver.sender.replaceTrack(track);
  transceiver.direction = "sendonly";
  const opus = (RTCRtpSender.getCapabilities("audio")?.codecs ?? []).filter(
    (codec) => codec.mimeType.toLowerCase() === "audio/opus"
  );
  if (!opus.length) throw new Error("Chromium Opus encoder is unavailable");
  transceiver.setCodecPreferences(opus);
  bridge.sendEvent({
    type: "audio-capture-state",
    session_id: sessionId,
    state: systemAudio.state()
  });
  return true;
}

async function attachScreenVideo(sessionId, session) {
  const transceiver = session.peer.getTransceivers().find((value) => (
    value.receiver.track.kind === "video"
  ));
  if (!transceiver) throw new Error("Android offer has no video transceiver");

  const track = await screenVideo.acquire(sessionId, session.displayId);
  if (!isActiveSession(sessionId, session)) {
    screenVideo.release(sessionId);
    return false;
  }
  session.videoTrack = track;
  const stream = new MediaStream([track]);
  await transceiver.sender.replaceTrack(track);
  transceiver.sender.setStreams(stream);
  session.videoStream = stream;
  transceiver.direction = "sendonly";
  configureVideoCodecs(transceiver);
  session.videoSender = transceiver.sender;
  return true;
}

function configureVideoCodecs(transceiver) {
  const capabilities = RTCRtpSender.getCapabilities("video")?.codecs ?? [];
  const h264 = capabilities
    .filter((codec) => codec.mimeType.toLowerCase() === "video/h264")
    .sort((left, right) => h264Preference(right) - h264Preference(left));
  const vp8 = capabilities.filter(
    (codec) => codec.mimeType.toLowerCase() === "video/vp8"
  );
  const support = capabilities.filter((codec) => [
    "video/rtx",
    "video/red",
    "video/ulpfec",
    "video/flexfec-03"
  ].includes(codec.mimeType.toLowerCase()));
  const codecs = [...h264, ...vp8, ...support];
  if (!h264.length && !vp8.length) {
    throw new Error("Chromium H.264/VP8 encoder is unavailable");
  }
  transceiver.setCodecPreferences(codecs);
}

async function configureVideoSender(sender, track) {
  const settings = track.getSettings?.() ?? {};
  const maxBitrate = bitrateForResolution(settings.width, settings.height);
  const parameters = sender.getParameters();
  parameters.encodings ??= [{}];
  if (!parameters.encodings.length) parameters.encodings.push({});
  parameters.encodings[0].maxBitrate = maxBitrate;
  parameters.encodings[0].maxFramerate = 30;
  parameters.encodings[0].scaleResolutionDownBy = 1;
  parameters.degradationPreference = "maintain-resolution";
  await sender.setParameters(parameters);
  return {
    max_bitrate: maxBitrate,
    max_framerate: 30,
    content_hint: track.contentHint,
    congestion_control: "webrtc-native",
    degradation_preference: "maintain-resolution"
  };
}

function bitrateForResolution(width = 0, height = 0) {
  const pixels = Number(width) * Number(height);
  if (pixels > 2560 * 1440) return 36_000_000;
  if (pixels > 1920 * 1080) return 20_000_000;
  return 12_000_000;
}

function h264Preference(codec) {
  const fmtp = codec.sdpFmtpLine?.toLowerCase() ?? "";
  let score = 0;
  if (fmtp.includes("packetization-mode=1")) score += 2;
  if (/profile-level-id=42/.test(fmtp)) score += 1;
  return score;
}

function currentVideoState() {
  const active = [...sessions.values()].find((session) => session.videoTrack);
  return {
    ...screenVideo.state(),
    encoding: active?.videoEncoding ?? null
  };
}

function isActiveSession(sessionId, session) {
  return !session.closed && sessions.get(sessionId) === session;
}

bridge.ready();

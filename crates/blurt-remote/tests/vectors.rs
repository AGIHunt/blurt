//! The wire against tests/remote-vectors/vectors.json, written by RemoteVectorsTests.swift: every message decodes and encodes to
//! the same JSON value, every binary packet to the same bytes, and the handshake comes out byte for byte from the fixed keys.

use blurt_remote::crypto::{self, PhoneHandshake, SealIn, SealOut};
use blurt_remote::packets::{self, FrameReader, PointerPacket, VideoPacket};
use blurt_remote::pairing::Pairing;
use blurt_remote::relay;
use blurt_remote::repair::{self, Feedback, Missing};
use blurt_remote::wire::{Crop, ToMac, ToPhone};
use serde_json::Value;

fn vectors() -> Value {
    let p = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../tests/remote-vectors/vectors.json");
    serde_json::from_slice(&std::fs::read(&p).expect("vectors.json")).expect("JSON")
}

fn hex(d: &[u8]) -> String {
    d.iter().map(|b| format!("{b:02x}")).collect()
}

fn unhex(s: &str) -> Vec<u8> {
    (0..s.len()).step_by(2).map(|i| u8::from_str_radix(&s[i..i + 2], 16).unwrap()).collect()
}

fn key32(s: &str) -> [u8; 32] {
    unhex(s).try_into().unwrap()
}

#[test]
fn version() {
    assert_eq!(vectors()["version"], crypto::VERSION);
}

#[test]
fn every_message_to_the_host() {
    let v = vectors();
    let list = v["toMac"].as_array().unwrap();
    assert_eq!(list.len(), 63);
    for e in list {
        let name = e["name"].as_str().unwrap();
        let m = ToMac::from_json(&e["json"]).unwrap_or_else(|| panic!("{name} doesn't decode"));
        assert_eq!(m.to_json(), e["json"], "{name} encodes differently");
        // through bytes too
        assert_eq!(ToMac::decode(&m.encode()), Some(m), "{name}");
    }
}

#[test]
fn every_message_to_the_phone() {
    let v = vectors();
    let list = v["toPhone"].as_array().unwrap();
    assert_eq!(list.len(), 46);
    for e in list {
        let name = e["name"].as_str().unwrap();
        let m = ToPhone::from_json(&e["json"]).unwrap_or_else(|| panic!("{name} doesn't decode"));
        assert_eq!(m.to_json(), e["json"], "{name} encodes differently");
        assert_eq!(ToPhone::decode(&m.encode()), Some(m), "{name}");
    }
}

#[test]
fn pointer_packets() {
    for e in vectors()["pointer"].as_array().unwrap() {
        let b = unhex(e["hex"].as_str().unwrap());
        let p = PointerPacket::decode(&b).unwrap_or_else(|| panic!("{}", e["name"]));
        assert_eq!(hex(&p.encode()), e["hex"].as_str().unwrap());
    }
    assert_eq!(PointerPacket::decode(&unhex("000000c03f000010c0")), Some(PointerPacket::Move { dx: 1.5, dy: -2.25, seq: None }));
    // numbered (1.0.17+): four more bytes, and the same move to a host that reads only nine
    let numbered = vectors()["pointer"].as_array().unwrap().iter().find(|e| e["name"] == "move_seq").expect("move_seq")["hex"].as_str().unwrap().to_string();
    assert_eq!(PointerPacket::decode(&unhex(&numbered)), Some(PointerPacket::Move { dx: 1.5, dy: -2.25, seq: Some(258) }));
}

#[test]
fn pointer_to_with_its_number() {
    let v = vectors();
    let find = |name: &str| v["toMac"].as_array().unwrap().iter().find(|e| e["name"] == name).unwrap_or_else(|| panic!("{name}"))["json"].clone();
    assert_eq!(ToMac::from_json(&find("pointer_to_seq")), Some(ToMac::PointerTo { x: 0.5, y: 0.75, seq: Some(7) }));
    // without one, as phones before 1.0.17 send it: no key at all
    let plain = find("pointer_to");
    assert!(matches!(ToMac::from_json(&plain), Some(ToMac::PointerTo { seq: None, .. })));
    assert!(plain["pointerTo"].get("seq").is_none());
    assert_eq!(ToMac::from_json(&plain).unwrap().to_json(), plain);
}

#[test]
fn cursor() {
    let v = vectors();
    let c = &v["cursor"];
    assert_eq!(hex(&packets::cursor(c["x"].as_f64().unwrap() as f32, c["y"].as_f64().unwrap() as f32, None)), c["hex"].as_str().unwrap());
    // with the phone's number (1.0.17+): 12 bytes
    let c = &v["cursorSeq"];
    let (x, y, seq) = (c["x"].as_f64().unwrap() as f32, c["y"].as_f64().unwrap() as f32, c["seq"].as_u64().unwrap() as u32);
    assert_eq!(hex(&packets::cursor(x, y, Some(seq))), c["hex"].as_str().unwrap());
    assert_eq!(packets::cursor_from(&unhex(c["hex"].as_str().unwrap())), Some((x, y, Some(seq))));
    assert_eq!(packets::cursor_from(&unhex(v["cursor"]["hex"].as_str().unwrap())), Some((x, y, None)));
}

#[test]
fn video_payload_and_pieces() {
    let v = vectors();
    let p = &v["video"]["payload"];
    let crop = Crop {
        x: p["crop"]["x"].as_f64().unwrap() as f32,
        y: p["crop"]["y"].as_f64().unwrap() as f32,
        w: p["crop"]["w"].as_f64().unwrap() as f32,
        h: p["crop"]["h"].as_f64().unwrap() as f32,
    };
    let sets: Vec<Vec<u8>> = p["parameterSets"].as_array().unwrap().iter().map(|s| unhex(s.as_str().unwrap())).collect();
    let picture = unhex(p["picture"].as_str().unwrap());
    let packed = packets::pack_payload(crop, &sets, &picture);
    assert_eq!(hex(&packed), p["hex"].as_str().unwrap());
    let back = packets::unpack_payload(&packed).unwrap();
    assert_eq!((back.crop, back.parameter_sets, back.picture), (crop, sets, picture));

    let k = &v["video"]["packets"];
    let pieces = VideoPacket::split(
        &packed,
        k["frame"].as_u64().unwrap() as u32,
        k["keyframe"].as_bool().unwrap(),
        k["captured"].as_f64().unwrap(),
        k["pieceSize"].as_u64().unwrap() as usize,
    );
    let want: Vec<&str> = k["hex"].as_array().unwrap().iter().map(|h| h.as_str().unwrap()).collect();
    assert_eq!(pieces.iter().map(|p| hex(&p.encode())).collect::<Vec<_>>(), want);
    let mut a = packets::VideoAssembler::new();
    let whole: Vec<_> = want.iter().filter_map(|h| a.add(VideoPacket::decode(&unhex(h)).unwrap())).collect();
    assert_eq!(whole.len(), 1);
    assert_eq!(whole[0].data, packed);
    assert_eq!(whole[0].captured, 1234.5);
}

#[test]
fn the_handshake_byte_for_byte() {
    let v = vectors();
    let h = &v["handshake"];
    let paired = unhex(h["paired"].as_str().unwrap());
    let phone_priv = key32(h["phoneEphPrivate"].as_str().unwrap());
    let host_priv = key32(h["macEphPrivate"].as_str().unwrap());
    let nonce = key32(h["nonce"].as_str().unwrap());
    let id = h["id"].as_str().unwrap();

    assert_eq!(hex(&crypto::public_key(phone_priv)), h["phoneEph"].as_str().unwrap());
    assert_eq!(hex(&crypto::public_key(host_priv)), h["macEph"].as_str().unwrap());
    let (_, secret) = crypto::x25519(host_priv, &unhex(h["phoneEph"].as_str().unwrap())).unwrap();
    assert_eq!(hex(&secret), h["sharedSecret"].as_str().unwrap());
    let t = crypto::transcript(id, &unhex(h["phoneEph"].as_str().unwrap()), &unhex(h["macEph"].as_str().unwrap()));
    assert_eq!(hex(&t), h["transcript"].as_str().unwrap());
    assert_eq!(hex(&crypto::proof(&paired, &t)), h["proof"].as_str().unwrap());
    let (to_host, to_phone) = crypto::session_keys(&secret, &paired, &t);
    assert_eq!(hex(&to_host), h["keyToMac"].as_str().unwrap());
    assert_eq!(hex(&to_phone), h["keyToPhone"].as_str().unwrap());
    assert_eq!(hex(&crypto::commitment(&nonce)), h["commitment"].as_str().unwrap());
    assert_eq!(crypto::check(&t, &nonce), h["check"].as_str().unwrap());

    // the hellos, as JSON values
    let phone = PhoneHandshake::with(id, &paired, phone_priv, nonce);
    let hello: Value = serde_json::from_slice(&phone.hello()).unwrap();
    assert_eq!(hello, h["phoneHello"]);
    let answer = crypto::answer(&phone.hello(), host_priv, |asked| (asked == id).then(|| paired.clone()));
    let reply: Value = serde_json::from_slice(&answer.reply).unwrap();
    assert_eq!(reply, h["macHello"]);
    let refused: Value = serde_json::from_slice(&crypto::refusal("not_paired")).unwrap();
    assert_eq!(refused, h["macHelloRefused"]);
    let mut host = answer.keys.unwrap();
    assert_eq!(host.transcript, t);
    assert_eq!(host.check_revealing(&nonce).as_deref(), h["check"].as_str());
    let mut phone_keys = phone.finish(&answer.reply).unwrap();

    // the stream, phone → host: sealed from the plain bytes, and opened back
    let mut out = SealOut::new(&to_host);
    for (i, f) in h["tcpPhoneToMac"].as_array().unwrap().iter().enumerate() {
        let plain = unhex(f["plain"].as_str().unwrap());
        let sealed = out.seal(&plain);
        assert_eq!(hex(&sealed), f["sealed"].as_str().unwrap(), "frame {i}");
        if let Some(framed) = f["framed"].as_str() {
            assert_eq!(hex(&FrameReader::framed(&sealed)), framed);
        }
        assert_eq!(phone_keys.out.seal(&plain), sealed);
        assert_eq!(host.inn.open(&sealed), Some(plain.clone()));
        if i == 0 {
            // the first sealed message is the hello that reveals the nonce
            match ToMac::decode(&plain[1..]) {
                Some(ToMac::Hello { device, mic_on_phone, nonce: Some(n), .. }) => {
                    assert_eq!((device.as_str(), mic_on_phone, n.as_slice()), ("Pixel", true, &nonce[..]));
                }
                other => panic!("not the hello: {other:?}"),
            }
        }
    }
    // host → phone
    for f in h["tcpMacToPhone"].as_array().unwrap() {
        let plain = unhex(f["plain"].as_str().unwrap());
        let sealed = host.out.seal(&plain);
        assert_eq!(hex(&sealed), f["sealed"].as_str().unwrap());
        assert_eq!(phone_keys.inn.open(&sealed), Some(plain.clone()));
        assert_eq!(ToPhone::decode(&plain[1..]), Some(ToPhone::UdpOk));
    }
    // datagrams, phone → host
    let mut udp_in = SealIn::new(&to_host);
    for f in h["udpPhoneToMac"].as_array().unwrap() {
        let plain = unhex(f["plain"].as_str().unwrap());
        let sealed = phone_keys.out.seal_packet(&plain, f["session"].as_u64().unwrap() as u32);
        assert_eq!(hex(&sealed), f["sealed"].as_str().unwrap(), "counter {}", f["counter"]);
        assert_eq!(crypto::session_of_packet(&sealed), Some(7));
        assert_eq!(udp_in.open_packet(&sealed), Some(plain));
    }
}

#[test]
fn video_repair() {
    let v = vectors();
    let r = &v["videoRepair"]["refresh"];
    let data = unhex(r["data"].as_str().unwrap());
    let pieces = VideoPacket::split_flagged(
        &data,
        r["frame"].as_u64().unwrap() as u32,
        r["keyframe"].as_bool().unwrap(),
        r["refresh"].as_bool().unwrap(),
        r["ackRequested"].as_bool().unwrap(),
        r["captured"].as_f64().unwrap(),
        r["pieceSize"].as_u64().unwrap() as usize,
    );
    let want: Vec<&str> = r["hex"].as_array().unwrap().iter().map(|h| h.as_str().unwrap()).collect();
    assert_eq!(pieces.iter().map(|p| hex(&p.encode())).collect::<Vec<_>>(), want);
    for h in &want {
        let p = VideoPacket::decode(&unhex(h)).unwrap();
        assert!(p.refresh && p.ack_requested && !p.keyframe);
    }
    let par = &v["videoRepair"]["parity"];
    let made = repair::parity(&pieces, par["group"].as_u64().unwrap() as usize);
    let want: Vec<&str> = par["hex"].as_array().unwrap().iter().map(|h| h.as_str().unwrap()).collect();
    assert_eq!(made.iter().map(|p| hex(&p.encode())).collect::<Vec<_>>(), want);
    // and the parity piece rebuilds the piece it covers: drop piece 2, keep the parity piece
    let mut rx = repair::Receiver::new(false, true, 0.0);
    rx.add(VideoPacket::decode(&unhex(v["video"]["packets"]["hex"][0].as_str().unwrap())).unwrap(), 0.0); // nothing: not a keyframe of this stream
    let mut out = vec![];
    for p in pieces.iter().take(2).chain(made.iter()) {
        let mut q = VideoPacket::decode(&p.encode()).unwrap();
        q.keyframe = true; // the receiver starts from a keyframe
        out.extend(rx.add(q, 0.0));
    }
    match out.first() {
        Some(repair::Output::Frame(f)) => assert_eq!(f.data, data),
        other => panic!("not rebuilt: {other:?}"),
    }

    let fb = &v["videoRepair"]["feedback"];
    let expect = [
        ("nack", Feedback::Nack(vec![Missing { frame: 43, pieces: vec![1, 2] }, Missing { frame: 44, pieces: vec![] }])),
        ("ack", Feedback::Ack { newest: 43, earlier: 5 }),
        ("lost", Feedback::Lost { after: 42 }),
    ];
    for e in fb.as_array().unwrap() {
        let name = e["name"].as_str().unwrap();
        let bytes = unhex(e["hex"].as_str().unwrap());
        let f = Feedback::decode(&bytes).unwrap_or_else(|| panic!("{name}"));
        assert_eq!(hex(&f.encode()), e["hex"].as_str().unwrap(), "{name}");
        assert_eq!(Some(&f), expect.iter().find(|x| x.0 == name).map(|x| &x.1), "{name}");
    }
}

#[test]
fn relay_room() {
    let v = vectors();
    let r = &v["relayRoom"];
    assert_eq!(relay::room(&unhex(r["paired"].as_str().unwrap())), r["room"].as_str().unwrap());
}

#[test]
fn pairing_url() {
    let v = vectors();
    let p = Pairing {
        host_id: "host-id-1".into(),
        device_id: "device-id-1".into(),
        key: unhex(v["handshake"]["paired"].as_str().unwrap()),
        name: "Studio PC".into(),
        port: 50123,
        addresses: vec!["192.168.1.20".into(), "fe80::1".into()],
        relay: Some("wss://relay.example.com".into()),
    };
    assert_eq!(p.url(), v["pairingURL"].as_str().unwrap());
    assert_eq!(Pairing::parse(v["pairingURL"].as_str().unwrap()), Some(p));
}

#[test]
fn pairing_text() {
    let v = vectors();
    for c in v["pairingText"]["cases"].as_array().unwrap() {
        let text = c["text"].as_str().unwrap();
        assert_eq!(Pairing::find(text).map(|p| p.url()).as_deref(), c["link"].as_str(), "the link in: {text}");
    }
}

#[test]
fn go_between_and_the_moved_stream() {
    use blurt_remote::stream;
    let v = vectors();
    let g = &v["goBetween"];
    assert_eq!(g["address"].as_str(), Some(relay::GO_BETWEEN));
    assert_eq!(g["chunk"].as_u64(), Some(stream::CHUNK as u64));
    assert_eq!(g["window"].as_u64(), Some(stream::WINDOW));
    assert_eq!(g["feature"].as_str(), Some(blurt_remote::wire::MOVE));
    assert_eq!(g["overBudgetClose"].as_u64(), Some(relay::BUDGET as u64));

    // the messages
    let find = |list: &str, name: &str| v[list].as_array().unwrap().iter().find(|e| e["name"] == name).unwrap_or_else(|| panic!("{name}"))["json"].clone();
    assert_eq!(ToMac::from_json(&find("toMac", "stream_moved")), Some(ToMac::StreamMoved));
    assert_eq!(ToPhone::from_json(&find("toPhone", "stream_moved")), Some(ToPhone::StreamMoved));
    assert_eq!(ToPhone::from_json(&find("toPhone", "no_direct")), Some(ToPhone::NoDirect));
    match ToMac::from_json(&find("toMac", "hello_move")) {
        Some(ToMac::Hello { features: Some(f), .. }) => assert_eq!(f, ["move"]),
        other => panic!("{other:?}"),
    }
    match ToPhone::from_json(&find("toPhone", "session_go_between")) {
        Some(ToPhone::Session(i)) => {
            assert_eq!(i.features.as_deref(), Some(&["move".to_string()][..]));
            assert_eq!(i.relay.as_deref(), Some(relay::GO_BETWEEN));
        }
        other => panic!("{other:?}"),
    }
    // a session from a host before the go-between: no features
    match ToPhone::from_json(&find("toPhone", "session")) {
        Some(ToPhone::Session(i)) => assert_eq!(i.features, None),
        other => panic!("{other:?}"),
    }

    // kind 7 and 8 bodies
    let st = &v["stream"];
    for e in st["examples"].as_array().unwrap() {
        let off = e["offset"].as_u64().unwrap();
        let bytes = unhex(e["bytes"].as_str().unwrap());
        assert_eq!(hex(&stream::encode_chunk(off, &bytes)), e["body"].as_str().unwrap());
        let body = unhex(e["body"].as_str().unwrap());
        assert_eq!(stream::decode_chunk(&body), Some((off, &bytes[..])));
    }
    for e in v["streamAck"]["examples"].as_array().unwrap() {
        let next = e["next"].as_u64().unwrap();
        assert_eq!(hex(&stream::encode_ack(next)), e["body"].as_str().unwrap());
        assert_eq!(stream::decode_ack(&unhex(e["body"].as_str().unwrap())), Some(next));
    }

    // phone → host: the TCP frames of the handshake vector, then streamMoved as the last frame on the old stream (counter 2),
    // then the next frame (counter 3) in a kind-7 datagram: the implicit counters go on
    let h = &v["handshake"];
    let to_host = key32(h["keyToMac"].as_str().unwrap());
    let to_phone = key32(h["keyToPhone"].as_str().unwrap());
    let mut out = SealOut::new(&to_host);
    let mut inn = SealIn::new(&to_host);
    for f in h["tcpPhoneToMac"].as_array().unwrap() {
        let s = out.seal(&unhex(f["plain"].as_str().unwrap()));
        inn.open(&s).unwrap();
    }
    let m = &st["streamMoved"];
    assert_eq!(m["counter"].as_u64(), Some(2));
    let plain = unhex(m["plain"].as_str().unwrap());
    assert_eq!(ToMac::decode(&plain[1..]), Some(ToMac::StreamMoved));
    let sealed = out.seal(&plain);
    assert_eq!(hex(&sealed), m["sealed"].as_str().unwrap());
    assert_eq!(hex(&FrameReader::framed(&sealed)), m["framed"].as_str().unwrap());
    assert_eq!(inn.open(&sealed), Some(plain));
    let f = &st["frame"];
    assert_eq!(f["counter"].as_u64(), Some(3));
    let plain = unhex(f["plain"].as_str().unwrap());
    let framed = FrameReader::framed(&out.seal(&plain));
    assert_eq!(hex(&framed), f["framed"].as_str().unwrap());
    let p = &st["packet"];
    let body = stream::encode_chunk(p["offset"].as_u64().unwrap(), &framed);
    assert_eq!(hex(&body), p["body"].as_str().unwrap());
    let mut dplain = vec![7u8];
    dplain.extend_from_slice(&body);
    assert_eq!(hex(&dplain), p["plain"].as_str().unwrap());
    // the phone's datagrams before it: its UDP counter is past them
    let mut udp = SealOut::new(&to_host);
    for _ in 1..p["udpCounter"].as_u64().unwrap() {
        udp.seal_packet(&[4], 7);
    }
    let d = udp.seal_packet(&dplain, p["session"].as_u64().unwrap() as u32);
    assert_eq!(hex(&d), p["sealed"].as_str().unwrap());
    // and the host reads it back: the datagram, the chunk, the frame in the stream, the key it carries
    let mut udp_in = SealIn::new(&to_host);
    let opened = udp_in.open_packet(&d).unwrap();
    assert_eq!(opened[0], 7);
    let (off, bytes) = stream::decode_chunk(&opened[1..]).unwrap();
    assert_eq!(off, 0);
    let mut r = FrameReader::default();
    r.feed(bytes);
    let frame = r.next_frame().unwrap().unwrap();
    let k = inn.open(&frame).unwrap();
    assert_eq!(ToMac::decode(&k[1..]), Some(ToMac::Key { chord: blurt_remote::wire::Chord::new(1, "C"), down: None }));

    // host → phone: the ack, the host's first datagram
    let a = &v["streamAck"]["packet"];
    let mut plain = vec![8u8];
    plain.extend_from_slice(&stream::encode_ack(a["next"].as_u64().unwrap()));
    assert_eq!(hex(&plain), a["plain"].as_str().unwrap());
    assert_eq!(a["udpCounter"].as_u64(), Some(1));
    let d = SealOut::new(&to_phone).seal_packet(&plain, a["session"].as_u64().unwrap() as u32);
    assert_eq!(hex(&d), a["sealed"].as_str().unwrap());
}

/// A computer driving another (docs/design/remote-desktop-viewer.md): the feature names, the clipboard's limit, every key name
/// (RemoteKey.all), the nearby pairing's id prefix and key, a viewer's hello and screen request, and the modifier mapping.
#[test]
fn viewer() {
    use blurt_remote::keys;
    use blurt_remote::wire::{PixelSize, ScreenRequest};
    let v = vectors();
    let w = &v["viewer"];
    assert_eq!(w["feature"], blurt_remote::wire::VIEWER);
    assert_eq!(w["windowFeature"], blurt_remote::wire::WINDOW);
    assert_eq!(
        w["clipboardMaxBytes"].as_u64().unwrap() as usize,
        blurt_remote::wire::MAX_CLIPBOARD
    );
    let names: Vec<&str> = w["keys"]
        .as_array()
        .unwrap()
        .iter()
        .map(|k| k["name"].as_str().unwrap())
        .collect();
    assert_eq!(
        names,
        keys::ALL.to_vec(),
        "every key name, in RemoteKey.all's order"
    );
    assert_eq!(
        w["nearby"]["idPrefix"],
        blurt_remote::pairing::NEARBY_PREFIX
    );
    assert_eq!(
        hex(&blurt_remote::pairing::nearby_key()),
        w["nearby"]["key"].as_str().unwrap()
    );
    for m in w["modifierMap"].as_array().unwrap() {
        let (viewer, host) = (m["viewer"].as_str().unwrap(), m["host"].as_str().unwrap());
        let pressed = m["pressed"].as_u64().unwrap() as u8;
        assert_eq!(
            keys::map_mods(pressed, viewer, host, true),
            m["sent"].as_u64().unwrap() as u8,
            "{m}"
        );
        assert_eq!(
            keys::map_mods(pressed, viewer, host, false),
            pressed,
            "off: as pressed"
        );
    }
    let find = |name: &str| {
        v["toMac"]
            .as_array()
            .unwrap()
            .iter()
            .find(|e| e["name"] == name)
            .unwrap_or_else(|| panic!("{name}"))["json"]
            .clone()
    };
    let Some(ToMac::Screen(Some(r))) = ToMac::from_json(&find("screen_viewer")) else {
        panic!("screen_viewer")
    };
    let r: ScreenRequest = r;
    assert_eq!(
        r.window,
        Some(PixelSize {
            width: 2400,
            height: 1350
        })
    );
    assert_eq!(r.boxed(), (2400, 1350), "the window is the ceiling");
    assert!(
        matches!(ToMac::from_json(&find("hello_viewer")), Some(ToMac::Hello { mic_on_phone: false, features: Some(f), .. }) if f == ["move", "viewer"])
    );
    assert_eq!(
        ToMac::from_json(&find("keys_captured")),
        Some(ToMac::KeysCaptured(true))
    );
    assert_eq!(
        ToMac::from_json(&find("key_f13_down")),
        Some(ToMac::Key {
            chord: blurt_remote::wire::Chord::new(0, "F13"),
            down: Some(true)
        })
    );
}

/// Clipboard and files (2026-11-26): every new message as the engine sees it, the limits, the feature names, and names cleaned the
/// same way on every end.
#[test]
fn files() {
    use blurt_remote::files::{self, FileAnswer, FileInfo, FileOut};
    let v = vectors();
    let f = &v["files"];
    let n = |k: &str| f[k].as_i64().unwrap_or_else(|| panic!("{k}"));
    assert_eq!(n("chunk"), files::CHUNK as i64);
    assert_eq!(n("window"), files::WINDOW);
    assert_eq!(n("progressEvery"), files::PROGRESS_EVERY);
    assert_eq!(n("oldProgressEvery"), files::OLD_PROGRESS_EVERY);
    assert_eq!(n("minWindow"), files::MIN_WINDOW);
    assert_eq!(n("windowMilliseconds"), files::WINDOW_MILLISECONDS);
    for c in f["windowFor"].as_array().unwrap() {
        let r = c["rate"].as_f64().unwrap();
        assert_eq!(files::window((r > 0.0).then_some(r), true), c["window"].as_i64().unwrap(), "{c}");
        assert_eq!(files::window(Some(r), true), c["window"].as_i64().unwrap(), "{c}");
    }
    assert_eq!(n("maxSize"), files::MAX_SIZE);
    assert_eq!(n("maxCount"), files::MAX_COUNT as i64);
    assert_eq!(n("maxClipImage"), files::MAX_CLIP_IMAGE);
    assert_eq!(n("keepPartsSeconds"), files::KEEP_PARTS.as_secs() as i64);
    assert_eq!(n("resumeWaitSeconds"), files::RESUME_WAIT.as_secs() as i64);
    assert_eq!(n("askOnCellular"), files::ASK_ON_CELLULAR);
    assert_eq!(f["features"]["files"], blurt_remote::wire::FILES);
    assert_eq!(f["features"]["resume"], blurt_remote::wire::RESUME);
    assert_eq!(f["features"]["clipboard"], blurt_remote::wire::CLIPBOARD);
    for c in f["clean"].as_array().unwrap() {
        assert_eq!(files::clean(c["in"].as_str().unwrap()), c["out"].as_str().unwrap(), "{c}");
    }

    let find = |dir: &str, name: &str| {
        v[dir].as_array().unwrap().iter().find(|e| e["name"] == name).unwrap_or_else(|| panic!("{name}"))["json"].clone()
    };
    let to_mac = |name: &str| ToMac::from_json(&find("toMac", name)).unwrap();
    let to_phone = |name: &str| ToPhone::from_json(&find("toPhone", name)).unwrap();
    assert_eq!(
        to_mac("file_begin_batch").file_out(),
        Some(FileOut::Begin(FileInfo { id: "f2".into(), name: "照片 1.heic".into(), size: 2_400_000, clip: false, index: Some(1), count: Some(3), total: Some(7_000_000) }))
    );
    let Some(FileOut::Begin(clip)) = to_mac("file_begin_clip").file_out() else { panic!("file_begin_clip") };
    assert!(clip.clip && clip.index.is_none());
    // the engine's begin goes back out as the same JSON, `clip` left out when false
    assert_eq!(ToMac::from(FileOut::Begin(clip)).to_json(), find("toMac", "file_begin_clip"));
    assert_eq!(to_mac("get_clipboard"), ToMac::GetClipboard);
    assert_eq!(to_mac("file_progress_back").file_answer(), Some(FileAnswer::Progress { id: "h1".into(), bytes: 1 << 20 }));
    assert_eq!(to_mac("file_saved_back").file_answer(), Some(FileAnswer::Saved { id: "h1".into(), name: "report 2.pdf".into() }));
    assert_eq!(to_mac("file_failed_back").file_answer(), Some(FileAnswer::Failed { id: "h1".into(), why: "stopped".into() }));
    assert_eq!(to_phone("file_begin_back").file_out(), Some(FileOut::Begin(FileInfo { id: "h1".into(), name: "report.pdf".into(), size: 5, clip: false, index: Some(2), count: Some(2), total: Some(9) })));
    let Some(FileOut::Begin(back)) = to_phone("file_begin_back_clip").file_out() else { panic!("file_begin_back_clip") };
    assert_eq!((back.clip, back.name.as_str(), back.size), (true, "Text.txt", 70_000));
    assert_eq!(ToPhone::from(FileOut::Begin(back)).to_json(), find("toPhone", "file_begin_back_clip"));
    assert_eq!(to_phone("file_chunk_back").file_out(), Some(FileOut::Chunk { id: "h1".into(), data: b"hello".to_vec() }));
    assert_eq!(to_phone("file_end_back").file_out(), Some(FileOut::End { id: "h1".into() }));
    assert_eq!(to_phone("clipboard_none"), ToPhone::ClipboardNone { why: "empty".into() });
    // the host's answers to a file from the phone, as before
    assert_eq!(to_phone("file_progress").file_answer(), Some(FileAnswer::Progress { id: "f1".into(), bytes: 5 }));
    assert_eq!(ToPhone::from(FileAnswer::Failed { id: "f1".into(), why: "space".into() }).to_json(), find("toPhone", "file_failed"));
}

/// The joining side takes `newKey` only after the computer's question and its own user's yes to the digits, in either order
/// (join_gate.rs, the Mac's RemoteJoinGate): every case the Swift tests wrote.
#[test]
fn join_gate() {
    use blurt_remote::join_gate::{JoinEvent, JoinGate};
    let v = vectors();
    let cases = v["joinGate"]["cases"].as_array().expect("joinGate.cases");
    assert!(cases.len() >= 10);
    for c in cases {
        let events: Vec<JoinEvent> = c["events"]
            .as_array()
            .unwrap()
            .iter()
            .map(|e| JoinEvent::parse(e.as_str().unwrap()).unwrap_or_else(|| panic!("event {e}")))
            .collect();
        let want = c["stores"].as_u64().map(|i| i as usize);
        assert_eq!(JoinGate::run(&events), want, "{}", c["events"]);
    }
}

/// Blurt's public relay (docs/design/remote-go-between.md §The public relay): the message, the busy reason, and the numbers and text
/// messages of the `publicRelay` block, against public.rs.
#[test]
fn public_relay() {
    use blurt_remote::packets::Kind;
    use blurt_remote::public::{self, LeaseAnswer, Tickets};
    let v = vectors();
    let find = |name: &str| v["toPhone"].as_array().unwrap().iter().find(|e| e["name"] == name).unwrap_or_else(|| panic!("{name}"))["json"].clone();
    let m = ToPhone::from_json(&find("public_relay")).expect("public_relay decodes");
    assert_eq!(
        m,
        ToPhone::PublicRelay {
            address: "wss://relay.blurt.work".into(),
            room: "guZRlWLF0yQX0I21ZnxtHFAtfVV5pDTmSepPGKS3c8w".into(),
            ticket: "1764000060.vSDxp8K1xSfY.Zd8TTbFbCLl3pNcSNSWE0A".into(),
        }
    );
    assert_eq!(m.to_json(), find("public_relay"));
    assert_eq!(ToPhone::from_json(&find("screen_failed_busy")), Some(ToPhone::ScreenFailed(public::BUSY.into())));

    let p = &v["publicRelay"];
    assert_eq!(p["features"]["publicRelay"].as_str(), Some(blurt_remote::wire::PUBLIC_RELAY));
    assert_eq!(p["features"]["opus"].as_str(), Some(blurt_remote::wire::OPUS));
    let addresses: Vec<&str> = p["addresses"].as_array().unwrap().iter().map(|a| a.as_str().unwrap()).collect();
    assert_eq!(addresses, public::ADDRESSES);
    assert_eq!(p["opusKind"].as_u64(), Some(Kind::Opus as u64));
    assert_eq!(Kind::from_byte(9), Some(Kind::Opus));
    assert_eq!(p["giveUpSeconds"].as_f64(), Some(public::GIVE_UP.as_secs_f64()));
    assert_eq!(p["ticketWaitSeconds"].as_f64(), Some(public::TICKET_WAIT.as_secs_f64()));
    assert_eq!(p["picture"]["maxWidth"].as_i64(), Some(public::MAX_WIDTH));
    assert_eq!(p["picture"]["maxBitrate"].as_i64(), Some(public::MAX_BITRATE));
    assert_eq!(p["picture"]["maxFPS"].as_i64(), Some(public::MAX_FPS));
    assert_eq!(p["renewSeconds"].as_f64(), Some(public::RENEW_EVERY.as_secs_f64()));
    assert_eq!(p["askAgainSeconds"].as_f64(), Some(public::ASK_AGAIN.as_secs_f64()));
    assert_eq!(p["untouchedSeconds"].as_f64(), Some(public::UNTOUCHED.as_secs_f64()));
    assert_eq!(p["filesPerDay"].as_i64(), Some(public::FILES_PER_DAY));
    assert_eq!(p["askOver"].as_i64(), Some(public::ASK_OVER));
    assert_eq!(p["nobodyCame"].as_u64(), Some(public::NOBODY_CAME as u64));
    assert_eq!(p["busy"].as_str(), Some(public::BUSY));
    // the text messages, byte for byte where this side writes them, read where it reads them
    assert_eq!(p["leaseAsk"].as_str(), Some(public::lease(true).as_str()));
    assert_eq!(p["leaseFree"].as_str(), Some(public::lease(false).as_str()));
    let room = "guZRlWLF0yQX0I21ZnxtHFAtfVV5pDTmSepPGKS3c8w";
    assert_eq!(p["ticketAsk"].as_str(), Some(public::ticket_ask(room).as_str()));
    assert_eq!(
        Tickets::parse(p["ticketAnswer"].as_str().unwrap()),
        Some(Tickets::Given {
            relay: "wss://relay.blurt.work".into(),
            room: room.into(),
            mac: "1764000060.vSDxp8K1xSfY.WAcrp_CCMxTDXy-t3YDNzQ".into(),
            phone: "1764000060.vSDxp8K1xSfY.Zd8TTbFbCLl3pNcSNSWE0A".into(),
        })
    );
    let refused: Vec<Option<Tickets>> = p["ticketRefused"].as_array().unwrap().iter().map(|t| Tickets::parse(t.as_str().unwrap())).collect();
    assert_eq!(refused, ["off", "alone", "limit", "bad"].map(|w| Some(Tickets::Refused(w.into()))));
    let leases: Vec<Option<LeaseAnswer>> = p["leaseAnswers"].as_array().unwrap().iter().map(|t| LeaseAnswer::parse(t.as_str().unwrap())).collect();
    assert_eq!(
        leases,
        [
            Some(LeaseAnswer::Granted { ttl: 75 }),
            Some(LeaseAnswer::Refused("full".into())),
            Some(LeaseAnswer::Refused("prefix".into())),
            Some(LeaseAnswer::Refused("expired".into())),
        ]
    );
}

/// Voice edit (docs/design/voice-edit.md): its key, the island's answers and how it ended, by their names on the wire.
#[test]
fn voice_edit() {
    use blurt_remote::wire::{BlurtCommand, EditOutcome};
    let v = vectors();
    let find = |list: &str, name: &str| v[list].as_array().unwrap().iter().find(|e| e["name"] == name).unwrap_or_else(|| panic!("{name}"))["json"].clone();
    assert_eq!(ToMac::from_json(&find("toMac", "edit_key")), Some(ToMac::EditKey { down: true }));
    assert_eq!(ToMac::from_json(&find("toMac", "edit_apply")), Some(ToMac::Blurt(BlurtCommand::EditApply)));
    let applied = ToPhone::from_json(&find("toPhone", "edited_applied"));
    assert_eq!(applied, Some(ToPhone::Edited { outcome: EditOutcome::Applied, changes: 3, text: None }));
    let Some(ToPhone::Edited { outcome: EditOutcome::Preview, changes: 1, text: Some(t) }) = ToPhone::from_json(&find("toPhone", "edited_preview")) else {
        panic!("edited_preview")
    };
    assert!(t.contains('\n'));
    for o in ["applied", "preview", "copied", "undone", "nothing", "failed"] {
        assert_eq!(EditOutcome::from_name(o).map(EditOutcome::name), Some(o));
    }
    assert_eq!(ToPhone::from_json(&serde_json::json!({"edited": {"outcome": "guessed", "changes": 1}})), None);
}

//! Blurt's remote host for Windows and Linux: what the Mac app does in Sources/BlurtApp/Remote, for the phone apps
//! (apps/ios, apps/android). Wire format: docs/design/remote-protocol.md, checked against tests/remote-vectors/vectors.json.
//! Notes on this host: docs/design/remote-hosts.md.
//!
//! Layout:
//!   host.rs           the contract between the platform-neutral server and each OS (screen, encoder, input)
//!   platform/windows  Windows: capture, hardware H.264/HEVC, SendInput
//!   platform/linux    Linux (Wayland first): xdg-desktop-portal ScreenCast + RemoteDesktop, PipeWire, GStreamer
//!   everything else   the protocol, crypto, session server: the same on both
//!     wire.rs         control messages (ToMac / ToPhone) in Swift's JSON shape
//!     crypto.rs       handshake, six digits, seals
//!     packets.rs      framing, pointer / video / cursor packets
//!     pairing.rs      the QR code's link
//!     join_gate.rs    the joining side's gate: newKey only after the question and its own user's yes
//!     relay.rs        the owner's relay, STUN, this machine's addresses
//!     rate.rs         the picture's rate control
//!     input.rs        clicks, drags, scroll phases and the coast, held keys: what the backend is told to press
//!     screen.rs       the stream: packets, pacing, back-pressure, refresh, cursor
//!     stream.rs       the stream after the move: ordered and reliable over UDP (kinds 7, 8), for the go-between
//!     repair.rs       the picture's repairs: pieces sent again (nack), recovery frames (ltr), parity (fec), the phone's receiver
//!     store.rs        paired devices, the host's settings, keys (through the app's secret store)
//!     mic.rs          the phone's microphone as dictation's source
//!     server.rs       listeners, pairing, sessions, the relay: the Host the app starts
//!     files.rs        files and the clipboard's content both ways: the sender, the receiver (parts kept for a resume)
//!     keys.rs         every key name, and a viewer's keyboard turned into them (docs/design/remote-desktop-viewer.md)
//!     public.rs       Blurt's public relay: its numbers, tickets, leases, the files a day
//!     opus.rs         voice as Opus (kind 9) on the public relay
//!     viewer.rs       the viewer: a computer driving another (the phone's end, grown up), its paired computers, nearby ones

pub mod host;
pub mod platform;

pub mod channel;
pub mod credit;
pub mod crypto;
pub mod displays;
pub mod agent;
pub mod files;
pub mod input;
pub mod join_gate;
pub mod keys;
pub mod mic;
pub mod opus;
pub mod packets;
pub mod pace;
pub mod pairing;
pub mod phone;
pub mod public;
pub mod rate;
pub mod relay;
pub mod repair;
pub mod screen;
pub mod server;
pub mod sharpen;
pub mod stream;
pub mod store;
pub mod viewer;
pub mod wire;


pub use server::{App, Host, HostConfig, Status};
pub use store::KeyStore;

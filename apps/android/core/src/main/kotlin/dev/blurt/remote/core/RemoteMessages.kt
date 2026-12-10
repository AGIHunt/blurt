// What the phone and the host say to each other once a session is up (Swift: RemoteMessages.swift; docs/design/remote-protocol.md §Messages).
// Control messages are JSON over the session's stream, in Swift's Codable shape (Json.kt). The pointer and scroll are small binary packets,
// over UDP while UDP works and over the stream otherwise, same bytes.
package dev.blurt.remote.core

import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import java.nio.ByteBuffer
import java.nio.ByteOrder

/** One step of a key sequence, run on the host so its timing doesn't depend on the network (Esc Esc). */
sealed class RemoteStep {
    data class Key(val chord: RemoteChord) : RemoteStep()
    data class Text(val text: String) : RemoteStep()
    /** ms */
    data class Wait(val ms: Int) : RemoteStep()

    fun toJson(): JsonObject = when (this) {
        is Key -> J.case("key", "_0" to chord.toJson())
        is Text -> J.case("text", "_0" to J.str(text))
        is Wait -> J.case("wait", "_0" to J.int(ms))
    }

    companion object {
        fun fromJson(e: JsonElement?): RemoteStep? {
            val (name, o) = J.case(e) ?: return null
            return when (name) {
                "key" -> Key(RemoteChord.fromJson(o["_0"]) ?: return null)
                "text" -> Text(J.str(o, "_0") ?: return null)
                "wait" -> Wait(J.int(o, "_0") ?: return null)
                else -> null
            }
        }
    }
}

enum class RemoteMouseButton(val raw: Int) {
    LEFT(0), RIGHT(1), MIDDLE(2);

    companion object { fun from(raw: Int?): RemoteMouseButton? = entries.firstOrNull { it.raw == raw } }
}

/** Blurt's own commands: the same actions as the host's hotkeys, whatever keys the user gave them there. */
enum class RemoteBlurtCommand(val raw: String) {
    SNAP("snap"), RECORD("record"), VOICE_NOTE("voiceNote"), COPY_TEXT("copyText"), TRANSLATE("translate"), CARDS("cards"),
    DICTATION_CANCEL("dictationCancel"), DICTATION_STRUCTURED("dictationStructured"), DICTATION_TRANSLATE("dictationTranslate"),
    DICTATION_SEND("dictationSend"),
    /** the answer to `ToPhone.Edited` (docs/design/voice-edit.md): write the rewrite it showed, drop it, or put the old text back. Only to a
     *  host whose session lists `edit` */
    EDIT_APPLY("editApply"), EDIT_DISCARD("editDiscard"), EDIT_UNDO("editUndo");

    companion object { fun from(raw: String?): RemoteBlurtCommand? = entries.firstOrNull { it.raw == raw } }
}

/** A three- or four-finger swipe and the like, as named moves; each host maps them to its own. */
enum class RemoteSystemMove(val raw: String) {
    MISSION_CONTROL("missionControl"), APP_EXPOSE("appExpose"), SPACE_LEFT("spaceLeft"), SPACE_RIGHT("spaceRight"), ZOOM_IN("zoomIn"),
    ZOOM_OUT("zoomOut"), FIND_CURSOR("findCursor"), SECURE_ATTENTION("secureAttention");

    companion object { fun from(raw: String?): RemoteSystemMove? = entries.firstOrNull { it.raw == raw } }
}

enum class RemoteDictationPhase(val raw: String) {
    IDLE("idle"), LISTENING("listening"), TRANSCRIBING("transcribing"), POLISHING("polishing"), UNAVAILABLE("unavailable");

    companion object { fun from(raw: String?): RemoteDictationPhase? = entries.firstOrNull { it.raw == raw } }
}

/** How a voice edit ended (docs/design/voice-edit.md). `nothing`: no change came of it; `failed`: a `notice` says why. */
enum class RemoteEditOutcome(val raw: String) {
    APPLIED("applied"), PREVIEW("preview"), COPIED("copied"), UNDONE("undone"), NOTHING("nothing"), FAILED("failed");

    companion object { fun from(raw: String?): RemoteEditOutcome? = entries.firstOrNull { it.raw == raw } }
}

/** The app in front: a bundle id on a Mac, the exe name on Windows, the desktop file id (or WM class) on Linux. */
data class RemoteFront(val bundle: String, val name: String) {
    fun toJson(): JsonObject = J.obj("bundle" to J.str(bundle), "name" to J.str(name))

    companion object {
        fun fromJson(e: JsonElement?): RemoteFront? {
            val o = e as? JsonObject ?: return null
            return RemoteFront(J.str(o, "bundle") ?: return null, J.str(o, "name") ?: return null)
        }
    }
}

/**
 * One of the computer's displays: its frame in points in the desktop's own coordinates (top-left origin, y down, as the arrangement in the
 * computer's display settings), so the phone can draw the arrangement to scale.
 */
data class RemoteLegend(
    val base: String,
    val shift: String,
    /** with AltGr; null where the key has no third character */
    val altGr: String? = null,
)

/** What the computer's keyboard layout prints on its keys, by wire name (a US position), and the input source's own name. */
data class RemoteLegends(val source: String, val keys: Map<String, RemoteLegend>) {
    operator fun get(name: String): RemoteLegend? = keys[name]

    fun toJson(): JsonObject = J.obj("source" to J.str(source), "keys" to JsonObject(keys.mapValues { (_, k) ->
        J.obj("base" to J.str(k.base), "shift" to J.str(k.shift), "altGr" to k.altGr?.let { J.str(it) })
    }))

    companion object {
        /** the keys a layout may print something else on */
        val names: List<String> = "`1234567890-=QWERTYUIOP[]\\ASDFGHJKL;'ZXCVBNM,./".map { it.toString() }

        fun fromJson(e: JsonElement?): RemoteLegends? {
            val o = e as? JsonObject ?: return null
            val keys = o["keys"] as? JsonObject ?: return null
            return RemoteLegends(J.str(o, "source") ?: return null, keys.mapValues { (_, v) ->
                val k = v as? JsonObject ?: return null
                RemoteLegend(J.str(k, "base") ?: return null, J.str(k, "shift") ?: return null, J.str(k, "altGr"))
            })
        }
    }
}

data class RemoteDisplay(
    /** stable while the display stays connected */
    val id: String,
    val name: String,
    val x: Double,
    val y: Double,
    val width: Double,
    val height: Double,
    /** the menu bar's / primary display */
    val main: Boolean,
) {
    fun toJson(): JsonObject = J.obj("id" to J.str(id), "name" to J.str(name), "x" to J.double(x), "y" to J.double(y), "width" to J.double(width),
        "height" to J.double(height), "main" to J.bool(main))

    companion object {
        fun fromJson(e: JsonElement?): RemoteDisplay? {
            val o = e as? JsonObject ?: return null
            return RemoteDisplay(J.str(o, "id") ?: return null, J.str(o, "name") ?: return null, J.double(o, "x") ?: return null,
                J.double(o, "y") ?: return null, J.double(o, "width") ?: return null, J.double(o, "height") ?: return null,
                J.bool(o, "main") ?: return null)
        }
    }
}

data class RemoteCandidate(val host: String, /** u16 */ val port: Int) {
    fun toJson(): JsonObject = J.obj("host" to J.str(host), "port" to J.int(port))

    companion object {
        fun fromJson(e: JsonElement?): RemoteCandidate? {
            val o = e as? JsonObject ?: return null
            return RemoteCandidate(J.str(o, "host") ?: return null, J.uint16(o, "port") ?: return null)
        }
    }
}

data class RemoteSessionInfo(
    /** the computer's name, whatever it is: the field keeps its name on the wire */
    val macName: String,
    /** u16 */
    val udpPort: Int,
    /** u32 */
    val udpSession: Long,
    /** false: the host can't press keys or move the pointer yet (Accessibility, Wayland's Remote Desktop, an elevated window) */
    val canControl: Boolean,
    val version: String,
    /** over the relay: where the host may be reached directly */
    val candidates: List<RemoteCandidate> = emptyList(),
    /** the main display, width ÷ height */
    val displayAspect: Double = 1.6,
    /** the relay the host's owner set up */
    val relay: String? = null,
    /** "mac", "windows" or "linux"; null from a Mac before 1.0.15 */
    val platform: String? = RemoteHost.MAC.raw,
    /** what the host can do beyond the base protocol (RemoteFeature): `["move"]` from a host that moves the stream onto the direct path.
     *  null from hosts before the go-between */
    val features: List<String>? = null,
) {
    val host: RemoteHost get() = RemoteHost.from(platform)

    fun toJson(): JsonObject = J.obj(
        "macName" to J.str(macName), "udpPort" to J.int(udpPort), "udpSession" to J.int(udpSession), "canControl" to J.bool(canControl),
        "version" to J.str(version), "candidates" to J.list(candidates) { it.toJson() }, "displayAspect" to J.double(displayAspect),
        "relay" to J.str(relay), "platform" to J.str(platform), "features" to J.list(features) { JsonPrimitive(it) },
    )

    companion object {
        fun fromJson(e: JsonElement?): RemoteSessionInfo? {
            val o = e as? JsonObject ?: return null
            return RemoteSessionInfo(
                J.str(o, "macName") ?: return null, J.uint16(o, "udpPort") ?: return null, J.uint32(o, "udpSession") ?: return null,
                J.bool(o, "canControl") ?: return null, J.str(o, "version") ?: return null,
                J.list(o, "candidates") { RemoteCandidate.fromJson(it) } ?: return null, J.double(o, "displayAspect") ?: return null,
                J.str(o, "relay"), J.str(o, "platform"), if (J.has(o, "features")) J.list(o, "features") { (it as? JsonPrimitive)?.takeIf { p -> p.isString }?.content } ?: return null else null,
            )
        }
    }
}

/** What an end can do beyond the base protocol, named in `ToMac.hello.features` and `RemoteSessionInfo.features`. */
object RemoteFeature {
    /** the stream moves onto the direct UDP path after `udpOK` (the go-between: remote-go-between.md) */
    const val MOVE = "move"
    /** in `session.features`: the host takes files (`fileBegin` …). In `hello.features`: this phone takes files from the host */
    const val FILES = "files"
    /** both ways: this end answers every fileBegin at once with what it has of it, and keeps a dropped file's part an hour */
    const val RESUME = "resume"
    /** in `session.features`: the host answers `getClipboard` and takes `clip` files */
    const val CLIPBOARD = "clipboard"
    /** in `hello.features`: this phone can go on at Blurt's public relay after `noDirect` (`ToPhone.PublicRelay`). In `session.features`: this
     *  host can take it there (remote-go-between.md §The public relay) */
    const val PUBLIC_RELAY = "publicRelay"
    /** in `hello.features`: this phone can send its voice as Opus (frame kind 9). In `session.features`: this host can hear it */
    const val OPUS = "opus"
    /** in `session.features`: the host can change text by voice (`editKey`, `edited`): docs/design/voice-edit.md */
    const val EDIT = "edit"
}

/** Phone → host. */
sealed class ToMac {
    /** `down` null = press and release; true / false hold a key across messages (⌘ during ⌘Tab). */
    data class Key(val chord: RemoteChord, val down: Boolean? = null) : ToMac()
    /** the modifiers the phone holds right now (sticky keys), RemoteModifiers bits: they apply to clicks and scrolls too */
    data class Mods(val mods: Int) : ToMac()
    data class Run(val steps: List<RemoteStep>) : ToMac()
    data class Text(val text: String) : ToMac()
    data class Button(val button: RemoteMouseButton, val down: Boolean) : ToMac()
    /** the left button down for a drag: a click count of its own, so it isn't taken for a double click that selects words */
    data object DragBegin : ToMac()
    data class DictationKey(val down: Boolean) : ToMac()
    /** the phone's Edit key: what is said next changes the text in the field (docs/design/voice-edit.md). A tap starts and a tap ends it, or it
     *  is held, as the computer's own edit key. Only to a host whose session lists `edit` */
    data class EditKey(val down: Boolean) : ToMac()
    data class Blurt(val command: RemoteBlurtCommand) : ToMac()
    data class System(val move: RemoteSystemMove) : ToMac()
    /** Mac only */
    data class Activate(val bundle: String) : ToMac()
    /** a word on the host's screen, where the user is looking */
    data class Hud(val text: String) : ToMac()
    /** `nonce`: what the handshake's hello committed to (RemoteCrypto.check). `features`: what this phone can do beyond the base protocol
     *  (RemoteFeature), `["move"]` from a phone that moves its stream onto the direct path; null from phones before the go-between */
    class Hello(val device: String, val micOnPhone: Boolean, val nonce: ByteArray? = null, val features: List<String>? = null) : ToMac() {
        override fun equals(other: Any?): Boolean = other is Hello && other.device == device && other.micOnPhone == micOnPhone &&
            (other.nonce?.let { n -> nonce?.contentEquals(n) == true } ?: (nonce == null)) && other.features == features

        override fun hashCode(): Int = device.hashCode() * 31 + (nonce?.contentHashCode() ?: 0)
        override fun toString(): String = "Hello(device=$device, micOnPhone=$micOnPhone, nonce=${nonce?.size}, features=$features)"
    }
    data class SetMicOnPhone(val on: Boolean) : ToMac()
    /** nothing held any more: the phone left the app or the screen locked */
    data object ReleaseAll : ToMac()
    /** `ToPhone.NewKey` is stored: this phone is paired */
    data object KeyStored : ToMac()
    /** show this, or stop showing (null) */
    data class Screen(val request: RemoteScreenRequest?) : ToMac()
    /** the part of the screen to send */
    data class ScreenCrop(val crop: RemoteCrop) : ToMac()
    /** the pointer to this place on the screen being shown, 0…1. `seq`: its number among this phone's pointer instructions
     *  (RemotePointerPacket.Move), u32, echoed in the cursor's place once made. 1.0.17+ */
    data class PointerTo(val x: Float, val y: Float, val seq: Long? = null) : ToMac()
    /** show this display (a RemoteDisplay id) from now on, the pointer in its middle; null: follow the pointer, the default. 1.0.15+ */
    data class ShowDisplay(val display: String?) : ToMac()
    /** the addresses this phone can be tried at, for a direct path */
    data class Candidates(val candidates: List<RemoteCandidate>) : ToMac()
    data object RequestKeyframe : ToMac()
    data class ScreenReport(val report: RemoteScreenReport) : ToMac()
    /** nobody is touching the phone: a few frames a second will do */
    data class ScreenPace(val idle: Boolean) : ToMac()
    /** this phone has dropped the host: the host drops it too */
    data object Unpair : ToMac()
    /** paired again: the old entry for this phone goes */
    data class Replaces(val deviceID: String) : ToMac()
    /** this host has no relay and the phone knows one, from another of its computers */
    data class OfferRelay(val address: String) : ToMac()
    /** measurements for the log (no screen content) */
    data class ScreenStats(val text: String) : ToMac()
    /** a test build's decoded frame */
    class ScreenSnapshot(val name: String, val jpeg: ByteArray) : ToMac() {
        override fun equals(other: Any?): Boolean = other is ScreenSnapshot && other.name == name && other.jpeg.contentEquals(jpeg)
        override fun hashCode(): Int = name.hashCode() * 31 + jpeg.contentHashCode()
        override fun toString(): String = "ScreenSnapshot(name=$name, ${jpeg.size} bytes)"
    }
    data class Ping(val t: Double) : ToMac()
    /** the last frame this phone writes to the old stream: what follows comes in kind-7 datagrams (remote-go-between.md §Moving the stream) */
    data object StreamMoved : ToMac()
    /** a viewer's clipboard text, sent while it has the keys (computers only; docs/design/remote-desktop-viewer.md) */
    data class Clipboard(val text: String) : ToMac()
    /** a viewer took the keys (true) or gave them back */
    data class KeysCaptured(val on: Boolean) : ToMac()
    /** 隐私屏: cover the host's own screen while controlled */
    data class PrivacyScreen(val on: Boolean) : ToMac()
    /** a file to the host's Downloads: its name and size, its bytes, the end (remote-protocol.md §Clipboard and files). `clip`: the
     *  clipboard's content, not a file to keep. `index`, `count`: its place in its batch, from 1, and how many; `total`: the batch's bytes */
    data class FileBegin(val id: String, val name: String, val size: Long, val clip: Boolean? = null, val index: Int? = null, val count: Int? = null,
                         val total: Long? = null) : ToMac()
    class FileChunk(val id: String, val data: ByteArray) : ToMac() {
        override fun equals(other: Any?): Boolean = other is FileChunk && other.id == id && other.data.contentEquals(data)
        override fun hashCode(): Int = id.hashCode() * 31 + data.contentHashCode()
        override fun toString(): String = "FileChunk(id=$id, ${data.size} bytes)"
    }
    data class FileEnd(val id: String) : ToMac()
    /** answers to a file from the host: how much is written (every 1 MiB, and at once on a begin when this end resumes), then saved or failed */
    data class FileProgress(val id: String, val bytes: Long) : ToMac()
    data class FileSaved(val id: String, val name: String) : ToMac()
    data class FileFailed(val id: String, val why: String) : ToMac()
    /** what is copied on the host, once: answered with ToPhone.Clipboard, a `clip` file, the copied files, or ToPhone.ClipboardNone */
    data object GetClipboard : ToMac()

    fun toJson(): JsonObject = when (this) {
        is Key -> J.case("key", "_0" to chord.toJson(), "down" to J.bool(down))
        is Mods -> J.case("mods", "_0" to J.int(mods))
        is Run -> J.case("run", "_0" to J.list(steps) { it.toJson() })
        is Text -> J.case("text", "_0" to J.str(text))
        is Button -> J.case("button", "_0" to J.int(button.raw), "down" to J.bool(down))
        DragBegin -> J.case("dragBegin")
        is DictationKey -> J.case("dictationKey", "down" to J.bool(down))
        is EditKey -> J.case("editKey", "down" to J.bool(down))
        is Blurt -> J.case("blurt", "_0" to J.str(command.raw))
        is System -> J.case("system", "_0" to J.str(move.raw))
        is Activate -> J.case("activate", "bundle" to J.str(bundle))
        is Hud -> J.case("hud", "_0" to J.str(text))
        is Hello -> J.case("hello", "device" to J.str(device), "micOnPhone" to J.bool(micOnPhone), "nonce" to J.data(nonce),
            "features" to J.list(features) { JsonPrimitive(it) })
        is SetMicOnPhone -> J.case("setMicOnPhone", "_0" to J.bool(on))
        ReleaseAll -> J.case("releaseAll")
        KeyStored -> J.case("keyStored")
        is Screen -> J.case("screen", "_0" to request?.toJson())
        is ScreenCrop -> J.case("screenCrop", "_0" to crop.toJson())
        is PointerTo -> J.case("pointerTo", "x" to J.float(x), "y" to J.float(y), "seq" to J.int(seq))
        is ShowDisplay -> J.case("showDisplay", "_0" to J.str(display))
        is Candidates -> J.case("candidates", "_0" to J.list(candidates) { it.toJson() })
        RequestKeyframe -> J.case("requestKeyframe")
        is ScreenReport -> J.case("screenReport", "_0" to report.toJson())
        is ScreenPace -> J.case("screenPace", "idle" to J.bool(idle))
        Unpair -> J.case("unpair")
        is Replaces -> J.case("replaces", "deviceID" to J.str(deviceID))
        is OfferRelay -> J.case("offerRelay", "_0" to J.str(address))
        is ScreenStats -> J.case("screenStats", "_0" to J.str(text))
        is ScreenSnapshot -> J.case("screenSnapshot", "name" to J.str(name), "jpeg" to J.data(jpeg))
        is Ping -> J.case("ping", "_0" to J.double(t))
        StreamMoved -> J.case("streamMoved")
        is Clipboard -> J.case("clipboard", "_0" to J.str(text))
        is KeysCaptured -> J.case("keysCaptured", "_0" to J.bool(on))
        is PrivacyScreen -> J.case("privacyScreen", "_0" to J.bool(on))
        is FileBegin -> J.case("fileBegin", "id" to J.str(id), "name" to J.str(name), "size" to J.int(size), "clip" to J.bool(clip),
            "index" to J.int(index), "count" to J.int(count), "total" to J.int(total))
        is FileChunk -> J.case("fileChunk", "id" to J.str(id), "data" to J.data(data))
        is FileEnd -> J.case("fileEnd", "id" to J.str(id))
        is FileProgress -> J.case("fileProgress", "id" to J.str(id), "bytes" to J.int(bytes))
        is FileSaved -> J.case("fileSaved", "id" to J.str(id), "name" to J.str(name))
        is FileFailed -> J.case("fileFailed", "id" to J.str(id), "why" to J.str(why))
        GetClipboard -> J.case("getClipboard")
    }

    /** UTF-8 JSON, the body of a control frame (after its kind byte). */
    fun encode(): ByteArray = J.bytes(toJson())

    companion object {
        /** null: not JSON, not this shape, or a case this version doesn't know (a newer phone). */
        fun decode(bytes: ByteArray): ToMac? = fromJson(J.parse(bytes))

        fun fromJson(e: JsonElement?): ToMac? {
            val (name, o) = J.case(e) ?: return null
            return when (name) {
                "key" -> Key(RemoteChord.fromJson(o["_0"]) ?: return null, J.bool(o, "down"))
                "mods" -> Mods(J.int(o, "_0")?.takeIf { it in 0..255 } ?: return null)
                "run" -> Run(J.list(o, "_0") { RemoteStep.fromJson(it) } ?: return null)
                "text" -> Text(J.str(o, "_0") ?: return null)
                "button" -> Button(RemoteMouseButton.from(J.int(o, "_0")) ?: return null, J.bool(o, "down") ?: return null)
                "dragBegin" -> DragBegin
                "dictationKey" -> DictationKey(J.bool(o, "down") ?: return null)
                "editKey" -> EditKey(J.bool(o, "down") ?: return null)
                "blurt" -> Blurt(RemoteBlurtCommand.from(J.str(o, "_0")) ?: return null)
                "system" -> System(RemoteSystemMove.from(J.str(o, "_0")) ?: return null)
                "activate" -> Activate(J.str(o, "bundle") ?: return null)
                "hud" -> Hud(J.str(o, "_0") ?: return null)
                "hello" -> Hello(J.str(o, "device") ?: return null, J.bool(o, "micOnPhone") ?: return null,
                    if (J.has(o, "nonce")) J.data(o, "nonce") ?: return null else null, if (J.has(o, "features")) J.list(o, "features") { (it as? JsonPrimitive)?.takeIf { p -> p.isString }?.content } ?: return null else null)
                "setMicOnPhone" -> SetMicOnPhone(J.bool(o, "_0") ?: return null)
                "releaseAll" -> ReleaseAll
                "keyStored" -> KeyStored
                "screen" -> Screen(if (J.has(o, "_0")) RemoteScreenRequest.fromJson(o["_0"]) ?: return null else null)
                "screenCrop" -> ScreenCrop(RemoteCrop.fromJson(o["_0"]) ?: return null)
                "pointerTo" -> PointerTo(J.float(o, "x") ?: return null, J.float(o, "y") ?: return null,
                    if (J.has(o, "seq")) J.uint32(o, "seq") ?: return null else null)
                "showDisplay" -> ShowDisplay(if (J.has(o, "_0")) J.str(o, "_0") ?: return null else null)
                "candidates" -> Candidates(J.list(o, "_0") { RemoteCandidate.fromJson(it) } ?: return null)
                "requestKeyframe" -> RequestKeyframe
                "screenReport" -> ScreenReport(RemoteScreenReport.fromJson(o["_0"]) ?: return null)
                "screenPace" -> ScreenPace(J.bool(o, "idle") ?: return null)
                "unpair" -> Unpair
                "replaces" -> Replaces(J.str(o, "deviceID") ?: return null)
                "offerRelay" -> OfferRelay(J.str(o, "_0") ?: return null)
                "screenStats" -> ScreenStats(J.str(o, "_0") ?: return null)
                "screenSnapshot" -> ScreenSnapshot(J.str(o, "name") ?: return null, J.data(o, "jpeg") ?: return null)
                "ping" -> Ping(J.double(o, "_0") ?: return null)
                "streamMoved" -> StreamMoved
                "clipboard" -> Clipboard(J.str(o, "_0") ?: return null)
                "keysCaptured" -> KeysCaptured(J.bool(o, "_0") ?: return null)
                "privacyScreen" -> PrivacyScreen(J.bool(o, "_0") ?: return null)
                "fileBegin" -> FileBegin(J.str(o, "id") ?: return null, J.str(o, "name") ?: return null, J.long(o, "size") ?: return null,
                    J.bool(o, "clip"), J.int(o, "index"), J.int(o, "count"), J.long(o, "total"))
                "fileChunk" -> FileChunk(J.str(o, "id") ?: return null, J.data(o, "data") ?: return null)
                "fileEnd" -> FileEnd(J.str(o, "id") ?: return null)
                "fileProgress" -> FileProgress(J.str(o, "id") ?: return null, J.long(o, "bytes") ?: return null)
                "fileSaved" -> FileSaved(J.str(o, "id") ?: return null, J.str(o, "name") ?: return null)
                "fileFailed" -> FileFailed(J.str(o, "id") ?: return null, J.str(o, "why") ?: return null)
                "getClipboard" -> GetClipboard
                else -> null
            }
        }
    }
}

/** Host → phone. */
sealed class ToPhone {
    data class Session(val info: RemoteSessionInfo) : ToPhone()
    data class CanControl(val on: Boolean) : ToPhone()
    data class Front(val front: RemoteFront) : ToPhone()
    data class Dictation(val phase: RemoteDictationPhase) : ToPhone()
    /** the words so far: what's final, then the part still being said */
    data class Live(val committed: String, val pending: String) : ToPhone()
    /** the mic level, 0…1, while listening */
    data class Level(val level: Float) : ToPhone()
    /** what a take typed, once it landed */
    data class Typed(val text: String) : ToPhone()
    /** what a voice edit came to: `changes` places written (`applied`), or the whole new text waiting for editApply / editDiscard (`preview`,
     *  `text`). Only answers `editKey` and the edit commands */
    data class Edited(val outcome: RemoteEditOutcome, val changes: Int, val text: String? = null) : ToPhone()
    /** short message for the user, already localised on the host */
    data class Notice(val text: String) : ToPhone()
    data class Pong(val t: Double) : ToPhone()
    data object UdpOK : ToPhone()
    data object Removed : ToPhone()
    data class Relay(val address: String?) : ToPhone()
    /** another phone took over: don't reconnect until the user touches this one */
    data object Replaced : ToPhone()
    /** the person at the computer ended this session: don't reconnect until the user asks */
    data object Ended : ToPhone()
    data class FileProgress(val id: String, val bytes: Long) : ToPhone()
    data class FileSaved(val id: String, val name: String) : ToPhone()
    data class FileFailed(val id: String, val why: String) : ToPhone()
    /** a code used over the relay: someone at the host has to say yes */
    data object PairingWaits : ToPhone()
    /** a voice note started from the phone wants the phone's microphone (true), or is over (false) */
    data class Listen(val on: Boolean) : ToPhone()
    /** first session after a scan: the QR code's key is spent, this one takes its place */
    class NewKey(val key: ByteArray) : ToPhone() {
        override fun equals(other: Any?): Boolean = other is NewKey && other.key.contentEquals(key)
        override fun hashCode(): Int = key.contentHashCode()
        override fun toString(): String = "NewKey(${key.size} bytes)"
    }
    /** the two clocks at one moment, so a frame's age can be read on the phone */
    data class Clock(val phone: Double, val mac: Double) : ToPhone()
    data class ScreenFailed(val text: String) : ToPhone()
    /** the source's size in points, the codec its frames are in ("hevc" when null), and which RemoteDisplay it is (null from older hosts).
     *  `features`: the repairs the host uses for this stream, of those the phone offered (RemoteVideoFeature); null = none. 1.0.15+ */
    data class ScreenView(
        val width: Double, val height: Double, val codec: String? = null, val display: String? = null, val features: List<String>? = null,
    ) : ToPhone()
    /** every display the computer has, whenever that changes (and once a session is up); only from hosts that can show more than one. 1.0.15+ */
    data class Displays(val displays: List<RemoteDisplay>) : ToPhone()
    /** what the computer's keyboard layout prints on its keys: once a session is up and whenever it changes, from hosts that can tell. 1.2+ */
    data class Legends(val legends: RemoteLegends) : ToPhone()
    class CursorShape(val png: ByteArray, val hotX: Double, val hotY: Double, val width: Double, val height: Double) : ToPhone() {
        override fun equals(other: Any?): Boolean = other is CursorShape && other.png.contentEquals(png) && other.hotX == hotX && other.hotY == hotY &&
            other.width == width && other.height == height

        override fun hashCode(): Int = png.contentHashCode() * 31 + width.hashCode()
        override fun toString(): String = "CursorShape(${png.size} bytes, hot=$hotX,$hotY, $width×$height)"
    }
    /** the last frame the host writes to the old stream: what follows comes in kind-7 datagrams */
    data object StreamMoved : ToPhone()
    /** on the go-between: the direct path didn't open in time, and this session can't continue there */
    data object NoDirect : ToPhone()
    /** sent just before `noDirect` to a phone that listed RemoteFeature.PUBLIC_RELAY: the session goes on at Blurt's public relay, in this room
     *  made for it, with this ticket. `address` must be one of RemotePublicRelay.ADDRESSES */
    data class PublicRelay(val address: String, val room: String, val ticket: String) : ToPhone()
    /** a computer host's clipboard text, while a viewer has the keys (phones never see it) */
    data class Clipboard(val text: String) : ToPhone()
    /** the host's screen locked (true) or opened again (false), and it can't show its lock screen: no frames meanwhile. 1.1.0+ */
    data class ScreenLocked(val locked: Boolean) : ToPhone()
    /** a file from the host, to a phone that named `files`: as ToMac.FileBegin, answered with ToMac.FileProgress / FileSaved / FileFailed */
    data class FileBegin(val id: String, val name: String, val size: Long, val clip: Boolean? = null, val index: Int? = null, val count: Int? = null,
                         val total: Long? = null) : ToPhone()
    class FileChunk(val id: String, val data: ByteArray) : ToPhone() {
        override fun equals(other: Any?): Boolean = other is FileChunk && other.id == id && other.data.contentEquals(data)
        override fun hashCode(): Int = id.hashCode() * 31 + data.contentHashCode()
        override fun toString(): String = "FileChunk(id=$id, ${data.size} bytes)"
    }
    data class FileEnd(val id: String) : ToPhone()
    /** getClipboard found nothing to give: `empty`, `locked`, `too_big`, `unsupported` */
    data class ClipboardNone(val why: String) : ToPhone()

    fun toJson(): JsonObject = when (this) {
        is Session -> J.case("session", "_0" to info.toJson())
        is CanControl -> J.case("canControl", "_0" to J.bool(on))
        is Front -> J.case("front", "_0" to front.toJson())
        is Dictation -> J.case("dictation", "_0" to J.str(phase.raw))
        is Live -> J.case("live", "committed" to J.str(committed), "pending" to J.str(pending))
        is Level -> J.case("level", "_0" to J.float(level))
        is Typed -> J.case("typed", "_0" to J.str(text))
        is Edited -> J.case("edited", "outcome" to J.str(outcome.raw), "changes" to J.int(changes), "text" to J.str(text))
        is Notice -> J.case("notice", "_0" to J.str(text))
        is Pong -> J.case("pong", "_0" to J.double(t))
        UdpOK -> J.case("udpOK")
        Removed -> J.case("removed")
        is Relay -> J.case("relay", "_0" to J.str(address))
        Replaced -> J.case("replaced")
        Ended -> J.case("ended")
        is FileProgress -> J.case("fileProgress", "id" to J.str(id), "bytes" to J.int(bytes))
        is FileSaved -> J.case("fileSaved", "id" to J.str(id), "name" to J.str(name))
        is FileFailed -> J.case("fileFailed", "id" to J.str(id), "why" to J.str(why))
        PairingWaits -> J.case("pairingWaits")
        is Listen -> J.case("listen", "_0" to J.bool(on))
        is NewKey -> J.case("newKey", "_0" to J.data(key))
        is Clock -> J.case("clock", "phone" to J.double(phone), "mac" to J.double(mac))
        is ScreenFailed -> J.case("screenFailed", "_0" to J.str(text))
        is ScreenView -> J.case("screenView", "width" to J.double(width), "height" to J.double(height), "codec" to J.str(codec), "display" to J.str(display),
            "features" to J.list(features) { JsonPrimitive(it) })
        is Legends -> J.case("legends", "_0" to legends.toJson())
        is Displays -> J.case("displays", "_0" to J.list(displays) { it.toJson() })
        is CursorShape -> J.case("cursorShape", "png" to J.data(png), "hotX" to J.double(hotX), "hotY" to J.double(hotY), "width" to J.double(width),
            "height" to J.double(height))
        StreamMoved -> J.case("streamMoved")
        NoDirect -> J.case("noDirect")
        is PublicRelay -> J.case("publicRelay", "address" to J.str(address), "room" to J.str(room), "ticket" to J.str(ticket))
        is Clipboard -> J.case("clipboard", "_0" to J.str(text))
        is ScreenLocked -> J.case("screenLocked", "_0" to J.bool(locked))
        is FileBegin -> J.case("fileBegin", "id" to J.str(id), "name" to J.str(name), "size" to J.int(size), "clip" to J.bool(clip),
            "index" to J.int(index), "count" to J.int(count), "total" to J.int(total))
        is FileChunk -> J.case("fileChunk", "id" to J.str(id), "data" to J.data(data))
        is FileEnd -> J.case("fileEnd", "id" to J.str(id))
        is ClipboardNone -> J.case("clipboardNone", "why" to J.str(why))
    }

    fun encode(): ByteArray = J.bytes(toJson())

    companion object {
        /** null: not JSON, not this shape, or a case this version doesn't know (a newer host). */
        fun decode(bytes: ByteArray): ToPhone? = fromJson(J.parse(bytes))

        fun fromJson(e: JsonElement?): ToPhone? {
            val (name, o) = J.case(e) ?: return null
            return when (name) {
                "session" -> Session(RemoteSessionInfo.fromJson(o["_0"]) ?: return null)
                "canControl" -> CanControl(J.bool(o, "_0") ?: return null)
                "front" -> Front(RemoteFront.fromJson(o["_0"]) ?: return null)
                "dictation" -> Dictation(RemoteDictationPhase.from(J.str(o, "_0")) ?: return null)
                "live" -> Live(J.str(o, "committed") ?: return null, J.str(o, "pending") ?: return null)
                "level" -> Level(J.float(o, "_0") ?: return null)
                "typed" -> Typed(J.str(o, "_0") ?: return null)
                "edited" -> Edited(RemoteEditOutcome.from(J.str(o, "outcome")) ?: return null, J.int(o, "changes") ?: return null, J.str(o, "text"))
                "notice" -> Notice(J.str(o, "_0") ?: return null)
                "pong" -> Pong(J.double(o, "_0") ?: return null)
                "udpOK" -> UdpOK
                "removed" -> Removed
                "relay" -> Relay(if (J.has(o, "_0")) J.str(o, "_0") ?: return null else null)
                "replaced" -> Replaced
                "ended" -> Ended
                "fileProgress" -> FileProgress(J.str(o, "id") ?: return null, J.long(o, "bytes") ?: return null)
                "fileSaved" -> FileSaved(J.str(o, "id") ?: return null, J.str(o, "name") ?: return null)
                "fileFailed" -> FileFailed(J.str(o, "id") ?: return null, J.str(o, "why") ?: return null)
                "pairingWaits" -> PairingWaits
                "listen" -> Listen(J.bool(o, "_0") ?: return null)
                "newKey" -> NewKey(J.data(o, "_0") ?: return null)
                "clock" -> Clock(J.double(o, "phone") ?: return null, J.double(o, "mac") ?: return null)
                "screenFailed" -> ScreenFailed(J.str(o, "_0") ?: return null)
                "screenView" -> ScreenView(J.double(o, "width") ?: return null, J.double(o, "height") ?: return null, J.str(o, "codec"), J.str(o, "display"),
                    if (J.has(o, "features")) J.list(o, "features") { (it as? JsonPrimitive)?.takeIf { p -> p.isString }?.content } ?: return null else null)
                "legends" -> Legends(RemoteLegends.fromJson(o["_0"]) ?: return null)
                "displays" -> Displays(J.list(o, "_0") { RemoteDisplay.fromJson(it) } ?: return null)
                "cursorShape" -> CursorShape(J.data(o, "png") ?: return null, J.double(o, "hotX") ?: return null, J.double(o, "hotY") ?: return null,
                    J.double(o, "width") ?: return null, J.double(o, "height") ?: return null)
                "streamMoved" -> StreamMoved
                "noDirect" -> NoDirect
                "publicRelay" -> PublicRelay(J.str(o, "address") ?: return null, J.str(o, "room") ?: return null, J.str(o, "ticket") ?: return null)
                "clipboard" -> Clipboard(J.str(o, "_0") ?: return null)
                "screenLocked" -> ScreenLocked(J.bool(o, "_0") ?: return null)
                "fileBegin" -> FileBegin(J.str(o, "id") ?: return null, J.str(o, "name") ?: return null, J.long(o, "size") ?: return null,
                    J.bool(o, "clip"), J.int(o, "index"), J.int(o, "count"), J.long(o, "total"))
                "fileChunk" -> FileChunk(J.str(o, "id") ?: return null, J.data(o, "data") ?: return null)
                "fileEnd" -> FileEnd(J.str(o, "id") ?: return null)
                "clipboardNone" -> ClipboardNone(J.str(o, "why") ?: return null)
                else -> null
            }
        }
    }
}

/** A frame's first byte says what follows. */
enum class RemoteFrameKind(val raw: Int) {
    /** JSON */
    CONTROL(0),
    /** 16 kHz mono PCM16 little-endian */
    AUDIO(1),
    /** RemotePointerPacket */
    POINTER(2),
    /** RemoteVideoPacket: datagrams, or the relay's stream */
    VIDEO(3),
    /** 8 bytes the other side sends straight back, datagrams only */
    PROBE(4),
    /** RemoteCursor: x, y as f32 LE, 0…1 of the source; outside it, the pointer is elsewhere */
    CURSOR(5),
    /** RemoteVideoFeedback, phone → host, datagrams only; only to a host that named a feature in screenView. 1.0.15+ */
    VIDEO_FEEDBACK(6),
    /** after the move: u64 BE offset ∥ up to 1,100 bytes of the sender's stream (RemoteStreamPacket), datagrams only */
    STREAM(7),
    /** u64 BE next: the receiver's next expected offset in the moved stream, cumulative; datagrams only */
    STREAM_ACK(8),
    /** one Opus packet: 20 ms of 16 kHz mono voice, about 32 kbps. Instead of kind 1 on the public relay (RemotePublicRelay) */
    OPUS(9);

    companion object { fun from(raw: Int): RemoteFrameKind? = entries.firstOrNull { it.raw == raw } }
}

enum class RemoteScrollPhase(val raw: Int) {
    BEGAN(1), CHANGED(2), ENDED(3);

    companion object { fun from(raw: Int): RemoteScrollPhase? = entries.firstOrNull { it.raw == raw } }
}

/** The pointer and scroll, one packet per display frame at most: a type byte, then f32 LE values. */
sealed class RemotePointerPacket {
    /** points on the host, after the phone's acceleration. `seq`: this phone's count of pointer instructions so far (moves and
     *  `ToMac.PointerTo` share it, from 1, wrapping), u32 LE, four more bytes after the two values; hosts before 1.0.17 read past them.
     *  A host that has seen one says how far it has got with every cursor place (RemoteCursor), so the phone knows which of its moves
     *  that place includes. */
    data class Move(val dx: Float, val dy: Float, val seq: Long? = null) : RemotePointerPacket()
    data class Scroll(val dx: Float, val dy: Float, val phase: RemoteScrollPhase) : RemotePointerPacket()
    /** the fingers left with this speed (points/s): the host coasts on from there */
    data class ScrollFling(val vx: Float, val vy: Float) : RemotePointerPacket()
    data object ScrollStop : RemotePointerPacket()

    fun encoded(): ByteArray {
        val b = ByteBuffer.allocate(13).order(ByteOrder.LITTLE_ENDIAN)
        when (this) {
            is Move -> {
                b.put(0).putFloat(dx).putFloat(dy)
                if (seq != null) b.putInt(seq.toInt())
            }
            is Scroll -> b.put(1).put(phase.raw.toByte()).putFloat(dx).putFloat(dy)
            is ScrollFling -> b.put(2).putFloat(vx).putFloat(vy)
            ScrollStop -> b.put(3)
        }
        return b.array().copyOf(b.position())
    }

    companion object {
        fun decode(d: ByteArray): RemotePointerPacket? {
            fun f(at: Int): Float? {
                if (d.size < at + 4) return null
                val r = ByteBuffer.wrap(d, at, 4).order(ByteOrder.LITTLE_ENDIAN).getFloat()
                return if (r.isFinite() && kotlin.math.abs(r) < 100_000) r else null
            }
            val t = d.firstOrNull()?.toInt() ?: return null
            return when (t) {
                0 -> Move(f(1) ?: return null, f(5) ?: return null,
                    if (d.size >= 13) ByteBuffer.wrap(d, 9, 4).order(ByteOrder.LITTLE_ENDIAN).getInt().toLong() and 0xFFFF_FFFFL else null)
                1 -> {
                    if (d.size < 2) return null
                    val p = RemoteScrollPhase.from(d[1].toInt() and 0xFF) ?: return null
                    Scroll(f(2) ?: return null, f(6) ?: return null, p)
                }
                2 -> ScrollFling(f(1) ?: return null, f(5) ?: return null)
                3 -> ScrollStop
                else -> null
            }
        }
    }
}

/**
 * Where the host's pointer is (frame kind 5): x, y as f32 LE, 0…1 of the display shown. To a phone that numbers its pointer instructions,
 * four more bytes: the newest of them the host has made (u32 LE). A place whose number is behind the phone's own count doesn't include
 * its last moves yet, so the phone keeps showing its own guess instead of jumping back to it. Phones before 1.0.17 take 8 bytes only,
 * and are never sent 12: they send no numbers.
 */
data class RemoteCursor(val x: Float, val y: Float, /** u32 */ val seq: Long? = null) {
    fun encoded(): ByteArray {
        val b = ByteBuffer.allocate(if (seq != null) 12 else 8).order(ByteOrder.LITTLE_ENDIAN).putFloat(x).putFloat(y)
        if (seq != null) b.putInt(seq.toInt())
        return b.array()
    }

    companion object {
        /** null: not 8 or 12 bytes, or not a place. */
        fun decode(d: ByteArray): RemoteCursor? {
            if (d.size != 8 && d.size != 12) return null
            val b = ByteBuffer.wrap(d).order(ByteOrder.LITTLE_ENDIAN)
            val x = b.getFloat(0)
            val y = b.getFloat(4)
            if (!x.isFinite() || !y.isFinite()) return null
            return RemoteCursor(x, y, if (d.size == 12) b.getInt(8).toLong() and 0xFFFF_FFFFL else null)
        }

        /** `a` is `b` or later, counting round (both u32): the host has made everything up to `b`. */
        fun covers(a: Long, b: Long): Boolean = (a - b).toInt() >= 0

        /**
         * How long the phone still keeps its own guess of the pointer before the host's last word replaces it; 0 or less: now.
         * `host`: the number that word came with. `sent`: the phone's own count. `quiet`: seconds since the phone last moved the pointer.
         * A word that includes everything sent counts at once. One that doesn't is the pointer before the last moves: taking it would jump
         * the pointer back and then forward again, so it waits for the one that does, however late the network makes it. Only a move lost
         * on the way never gets its number: after `max(0.5, 4 × rtt)` the host's word counts anyway (`lossless`, the relay's stream, where
         * nothing is lost but much can queue: 3 s). A host that sends no numbers (before 1.0.17): `max(0.12, 1.5 × rtt)`, as it was.
         */
        fun wait(host: Long?, sent: Long, quiet: Double, rtt: Double, lossless: Boolean): Double {
            if (host == null) return maxOf(0.12, rtt * 1.5) - quiet
            if (covers(host, sent)) return 0.0
            return (if (lossless) 3.0 else maxOf(0.5, rtt * 4)) - quiet
        }
    }
}

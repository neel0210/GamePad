package com.gamepad.remote.gamepad

import com.gamepad.remote.data.RemoteTheme

/**
 * Single-file JSON export/import for [LayoutPreset] (Phase 1 profile sharing).
 *
 * Pure Kotlin with no org.json dependency: the Android org.json stub throws in
 * JVM unit tests, and a hand-rolled codec keeps validation explicit. The file
 * carries a "type" marker plus "schemaVersion" so foreign files are rejected
 * with a clear message, unknown fields are ignored (forward-compatible minor
 * additions), and a newer major schema is refused instead of half-applied.
 */
object PresetCodec {
    const val SCHEMA_VERSION = 1
    const val FILE_TYPE = "gamepad-pro-layout-preset"

    /** Thrown with a user-readable message when a file cannot be imported. */
    class PresetFormatException(message: String) : Exception(message)

    fun encode(preset: LayoutPreset): String {
        val sb = StringBuilder()
        sb.append("{\n")
        field(sb, "type", quote(FILE_TYPE), first = true)
        field(sb, "app", quote("GamePad Pro"))
        field(sb, "schemaVersion", SCHEMA_VERSION.toString())
        field(sb, "name", quote(preset.name))
        field(sb, "consoleType", quote(preset.consoleType.name))
        field(sb, "leftHanded", preset.leftHanded.toString())
        field(sb, "mirrored", preset.mirrored.toString())
        field(sb, "deadZone", preset.deadZone.toString())
        field(sb, "stickSensitivity", preset.stickSensitivity.toString())
        field(sb, "remoteTheme", quote(preset.remoteTheme.name))
        preset.gameTitle?.takeIf { it.isNotBlank() }?.let {
            field(sb, "gameTitle", quote(it))
        }
        sb.append(",\n  \"placements\": [")
        preset.placements.forEachIndexed { i, p ->
            if (i > 0) sb.append(',')
            sb.append("\n    {\"id\": ").append(quote(p.id.name))
                .append(", \"x\": ").append(p.xNorm.toString())
                .append(", \"y\": ").append(p.yNorm.toString())
                .append(", \"scale\": ").append(p.scale.toString())
                .append(", \"opacity\": ").append(p.opacity.toString())
                .append('}')
        }
        if (preset.placements.isNotEmpty()) sb.append("\n  ")
        sb.append(']')
        if (preset.macroSteps.isNotEmpty()) {
            sb.append(",\n  \"macroSteps\": [")
            preset.macroSteps.forEachIndexed { i, step ->
                if (i > 0) sb.append(',')
                sb.append("\n    {\"buttonMask\": ").append(step.buttonMask)
                    .append(", \"durationMs\": ").append(step.durationMs)
                    .append('}')
            }
            sb.append("\n  ]")
        }
        sb.append("\n}\n")
        return sb.toString()
    }

    private fun field(sb: StringBuilder, key: String, rawValue: String, first: Boolean = false) {
        if (!first) sb.append(',')
        sb.append("\n  ").append(quote(key)).append(": ").append(rawValue)
    }

    private fun quote(value: String): String {
        val sb = StringBuilder(value.length + 2).append('"')
        for (c in value) {
            when (c) {
                '"' -> sb.append("\\\"")
                '\\' -> sb.append("\\\\")
                '\n' -> sb.append("\\n")
                '\r' -> sb.append("\\r")
                '\t' -> sb.append("\\t")
                '\b' -> sb.append("\\b")
                '\u000C' -> sb.append("\\f")
                else -> if (c < ' ') sb.append("\\u%04x".format(c.code)) else sb.append(c)
            }
        }
        return sb.append('"').toString()
    }

    fun decode(text: String): LayoutPreset {
        val root = JsonParser(text).parse() as? Map<*, *>
            ?: throw PresetFormatException("Not a GamePad Pro preset file (expected a JSON object).")

        val type = root["type"] as? String
        if (type != FILE_TYPE) {
            throw PresetFormatException(
                "Not a GamePad Pro preset file" +
                    (if (type != null) " (type is \"$type\")." else " (missing type marker).")
            )
        }
        val version = (root["schemaVersion"] as? Number)?.toDouble()
            ?: throw PresetFormatException("Preset file has no schemaVersion.")
        if (version % 1.0 != 0.0 || version < 1) {
            throw PresetFormatException("Preset file has an invalid schemaVersion: $version.")
        }
        if (version > SCHEMA_VERSION) {
            throw PresetFormatException(
                "This preset uses schema version ${version.toInt()}, but this version of " +
                    "GamePad Pro only supports up to $SCHEMA_VERSION. Update the app to import it."
            )
        }

        val name = (root["name"] as? String)?.trim()?.take(32)
        if (name.isNullOrEmpty()) {
            throw PresetFormatException("Preset file has no name.")
        }
        val consoleName = root["consoleType"] as? String
        val consoleType = ConsoleLayoutType.entries.firstOrNull { it.name == consoleName }
            ?: throw PresetFormatException("Preset file has an unknown consoleType: ${consoleName ?: "(missing)"}.")
        // Unknown theme (e.g. added by a newer minor version) falls back, not
        // fatal; the pre-rename default skin's stored name migrates to EMERALD.
        val remoteTheme = RemoteTheme.fromStoredName(root["remoteTheme"] as? String)

        return LayoutPreset(
            name = name,
            consoleType = consoleType,
            leftHanded = root["leftHanded"] as? Boolean ?: false,
            mirrored = root["mirrored"] as? Boolean ?: false,
            deadZone = number(root, "deadZone", 0.15).toFloat().coerceIn(0f, 0.5f),
            stickSensitivity = number(root, "stickSensitivity", 1.0).toFloat().coerceIn(0.5f, 2.0f),
            remoteTheme = remoteTheme,
            placements = decodePlacements(root["placements"], consoleType),
            gameTitle = (root["gameTitle"] as? String)?.trim()?.take(64)?.ifEmpty { null },
            macroSteps = decodeMacroSteps(root["macroSteps"])
        )
    }

    private fun number(root: Map<*, *>, key: String, default: Double): Double {
        val value = (root[key] as? Number)?.toDouble() ?: return default
        if (!value.isFinite()) throw PresetFormatException("Preset field \"$key\" is not a finite number.")
        return value
    }

    private fun decodePlacements(raw: Any?, consoleType: ConsoleLayoutType): List<ControlPlacement> {
        val defaults = ControllerLayoutEngine.defaultPlacements(consoleType)
        if (raw == null) return defaults
        val list = raw as? List<*>
            ?: throw PresetFormatException("Preset field \"placements\" must be an array.")
        val byId = mutableMapOf<ControlElementId, ControlPlacement>()
        for (entry in list) {
            val obj = entry as? Map<*, *> ?: continue
            // Unknown control ids (newer minor version) are skipped, not fatal.
            val id = ControlElementId.entries.firstOrNull { it.name == obj["id"] } ?: continue
            byId[id] = ControlPlacement(
                id = id,
                xNorm = finiteOr(obj, "x", 0.5).toFloat().coerceIn(0f, 1f),
                yNorm = finiteOr(obj, "y", 0.5).toFloat().coerceIn(0f, 1f),
                scale = finiteOr(obj, "scale", 1.0).toFloat().coerceIn(0.6f, 1.6f),
                opacity = finiteOr(obj, "opacity", 0.75).toFloat().coerceIn(0.2f, 1f)
            )
        }
        return ControllerLayoutEngine.mergePlacements(defaults, byId.values.toList())
    }

    private fun finiteOr(obj: Map<*, *>, key: String, default: Double): Double {
        val value = (obj[key] as? Number)?.toDouble() ?: return default
        return if (value.isFinite()) value else default
    }

    private fun decodeMacroSteps(raw: Any?): List<MacroStep> {
        if (raw == null) return emptyList()
        val list = raw as? List<*>
            ?: throw PresetFormatException("Preset field \"macroSteps\" must be an array.")
        if (list.size > MAX_MACRO_STEPS) {
            throw PresetFormatException("Preset macro has too many steps (${list.size}, max $MAX_MACRO_STEPS).")
        }
        return list.mapNotNull { entry ->
            val obj = entry as? Map<*, *> ?: return@mapNotNull null
            val mask = (obj["buttonMask"] as? Number)?.toInt() ?: return@mapNotNull null
            if (mask < 0) return@mapNotNull null
            val duration = (obj["durationMs"] as? Number)?.toLong() ?: 60L
            MacroStep(mask, duration.coerceIn(16L, 60_000L))
        }
    }

    private const val MAX_MACRO_STEPS = 512

    /** Minimal strict JSON parser: objects, arrays, strings, numbers, booleans, null. */
    private class JsonParser(private val text: String) {
        private var pos = 0

        fun parse(): Any? {
            val value = readValue(depth = 0)
            skipWhitespace()
            if (pos != text.length) fail("trailing content after JSON value")
            return value
        }

        private fun fail(reason: String): Nothing =
            throw PresetFormatException("Not a valid preset file: $reason (at character $pos).")

        private fun skipWhitespace() {
            while (pos < text.length && text[pos] in " \t\n\r") pos++
        }

        private fun peek(): Char {
            skipWhitespace()
            if (pos >= text.length) fail("unexpected end of file")
            return text[pos]
        }

        private fun readValue(depth: Int): Any? {
            if (depth > 32) fail("JSON nested too deeply")
            return when (val c = peek()) {
                '{' -> readObject(depth)
                '[' -> readArray(depth)
                '"' -> readString()
                't' -> readLiteral("true", true)
                'f' -> readLiteral("false", false)
                'n' -> readLiteral("null", null)
                '-', in '0'..'9' -> readNumber()
                else -> fail("unexpected character '$c'")
            }
        }

        private fun readObject(depth: Int): Map<String, Any?> {
            pos++ // '{'
            val map = mutableMapOf<String, Any?>()
            if (peek() == '}') {
                pos++
                return map
            }
            while (true) {
                if (peek() != '"') fail("expected object key")
                val key = readString()
                if (peek() != ':') fail("expected ':' after object key")
                pos++
                map[key] = readValue(depth + 1)
                when (peek()) {
                    ',' -> pos++
                    '}' -> {
                        pos++
                        return map
                    }
                    else -> fail("expected ',' or '}' in object")
                }
            }
        }

        private fun readArray(depth: Int): List<Any?> {
            pos++ // '['
            val list = mutableListOf<Any?>()
            if (peek() == ']') {
                pos++
                return list
            }
            while (true) {
                list.add(readValue(depth + 1))
                when (peek()) {
                    ',' -> pos++
                    ']' -> {
                        pos++
                        return list
                    }
                    else -> fail("expected ',' or ']' in array")
                }
            }
        }

        private fun readString(): String {
            pos++ // opening quote
            val sb = StringBuilder()
            while (true) {
                if (pos >= text.length) fail("unterminated string")
                val c = text[pos++]
                when {
                    c == '"' -> return sb.toString()
                    c == '\\' -> {
                        if (pos >= text.length) fail("unterminated escape")
                        when (val e = text[pos++]) {
                            '"' -> sb.append('"')
                            '\\' -> sb.append('\\')
                            '/' -> sb.append('/')
                            'b' -> sb.append('\b')
                            'f' -> sb.append('\u000C')
                            'n' -> sb.append('\n')
                            'r' -> sb.append('\r')
                            't' -> sb.append('\t')
                            'u' -> {
                                if (pos + 4 > text.length) fail("truncated unicode escape")
                                val hex = text.substring(pos, pos + 4)
                                val code = hex.toIntOrNull(16) ?: fail("invalid unicode escape")
                                sb.append(code.toChar())
                                pos += 4
                            }
                            else -> fail("invalid escape '\\$e'")
                        }
                    }
                    c < ' ' -> fail("unescaped control character in string")
                    else -> sb.append(c)
                }
            }
        }

        private fun readLiteral(word: String, value: Any?): Any? {
            if (!text.startsWith(word, pos)) fail("invalid literal")
            pos += word.length
            return value
        }

        private fun readNumber(): Double {
            val start = pos
            if (text[pos] == '-') pos++
            while (pos < text.length && text[pos].isDigit()) pos++
            if (pos < text.length && text[pos] == '.') {
                pos++
                while (pos < text.length && text[pos].isDigit()) pos++
            }
            if (pos < text.length && (text[pos] == 'e' || text[pos] == 'E')) {
                pos++
                if (pos < text.length && (text[pos] == '+' || text[pos] == '-')) pos++
                while (pos < text.length && text[pos].isDigit()) pos++
            }
            return text.substring(start, pos).toDoubleOrNull() ?: fail("invalid number")
        }
    }
}

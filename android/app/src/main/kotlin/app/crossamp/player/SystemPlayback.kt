// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

package app.crossamp.player

/** Sanitized owner snapshot shared by notification/session policies and tests. */
internal data class SystemPlayback(
    val status: String,
    val title: String,
    val subtitle: String?,
    val artist: String?,
    val album: String?,
    val mediaId: String?,
    val positionMs: Long,
    val durationMs: Long?,
    val canSeek: Boolean,
    val canNext: Boolean,
    val canPrevious: Boolean
) {
    companion object {
        fun from(data: Map<*, *>): SystemPlayback {
            fun text(key: String) = (data[key] as? String)?.takeIf { it.isNotBlank() }
            val name = text("title") ?: "CrossAmp"
            val streamTitle = text("streamTitle")
            val duration = (data["durationMs"] as? Number)?.toLong()?.takeIf { it > 0 }
            val seek = duration != null && data["canSeek"] != false && data["isLive"] != true
            val position = ((data["positionMs"] as? Number)?.toLong() ?: 0).coerceAtLeast(0)
            return SystemPlayback(
                data["status"] as? String ?: "stopped", streamTitle ?: name,
                name.takeIf { streamTitle != null && streamTitle != name }, text("artist"), text("album"), text("path"),
                if (seek) position.coerceAtMost(duration!!) else position,
                duration.takeIf { data["isLive"] != true && data["canSeek"] != false }, seek,
                data["canNext"] != false, data["canPrevious"] != false
            )
        }
    }
}

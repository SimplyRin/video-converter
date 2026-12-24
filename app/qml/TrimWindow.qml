// SPDX-License-Identifier: GPL-3.0-or-later

import QtQuick
import QtQuick.Controls.Fusion
import QtQuick.Layouts
import QtMultimedia

ApplicationWindow {
    id: trimWindow

    width: 681
    height: 820
    minimumWidth: 681
    maximumWidth: 681
    minimumHeight: 820
    maximumHeight: 820
    visible: false
    modality: Qt.ApplicationModal
    flags: Qt.Dialog
    title: "動画のトリミング"
    color: palette.window

    property int targetSizeMiB: 8
    property double startPosition: -1
    property double endPosition: -1
    property url previewSource: ""

    // The mixer opens docked to the right edge of this window and follows it
    // while docked. Dragging the mixer itself undocks it, after which the two
    // windows move independently.
    property bool mixerDocked: false
    // Set while we reposition the mixer ourselves, so its own position change
    // is not mistaken for the user dragging it.
    property bool movingMixer: false
    property real mixerAnchorX: 0
    property real mixerAnchorY: 0
    property real lastX: 0
    property real lastY: 0

    function openAudioMixer() {
        audioMixerWindow.openMixer()
        backend.dockWindowToRight(audioMixerWindow, trimWindow)
        lastX = trimWindow.x
        lastY = trimWindow.y
        mixerAnchorX = audioMixerWindow.x
        mixerAnchorY = audioMixerWindow.y
        mixerDocked = true
    }

    function shiftDockedMixer(deltaX, deltaY) {
        if (!mixerDocked || !audioMixerWindow.visible)
            return
        movingMixer = true
        audioMixerWindow.x += deltaX
        audioMixerWindow.y += deltaY
        mixerAnchorX = audioMixerWindow.x
        mixerAnchorY = audioMixerWindow.y
        // Cleared after the position change signals have been delivered.
        Qt.callLater(function() { trimWindow.movingMixer = false })
    }

    // A mixer position we did not set came from the user dragging it, so the
    // window stops following and stays where it was dropped.
    function undockMixerIfUserMoved() {
        if (!mixerDocked || movingMixer)
            return
        if (audioMixerWindow.x !== mixerAnchorX
            || audioMixerWindow.y !== mixerAnchorY) {
            mixerDocked = false
        }
    }

    onXChanged: {
        const deltaX = trimWindow.x - lastX
        lastX = trimWindow.x
        shiftDockedMixer(deltaX, 0)
    }

    onYChanged: {
        const deltaY = trimWindow.y - lastY
        lastY = trimWindow.y
        shiftDockedMixer(0, deltaY)
    }

    function synchronizeAudioPreviews(forcePosition) {
        for (let index = 0; index < audioPreviewPlayers.count; ++index) {
            const preview = audioPreviewPlayers.objectAt(index)
            if (preview)
                preview.synchronize(forcePosition)
        }
    }

    property var codecChoices: []

    readonly property string qualityUnit: backend.videoCodec === "gif" ? "レベル"
        : backend.usesQualityScale(backend.videoCodec) ? "q:v" : "CRF"
    property var formatChoices: []

    function refreshFormatChoices() {
        formatChoices = backend.outputFormatChoices()
        let index = 0
        for (let i = 0; i < formatChoices.length; ++i) {
            if (formatChoices[i].value === backend.outputFormat)
                index = i
        }
        formatBox.currentIndex = index
        if (formatChoices.length > 0 && formatChoices[index].value !== backend.outputFormat)
            backend.outputFormat = formatChoices[index].value
        refreshCodecChoices()
    }

    function refreshCodecChoices() {
        codecChoices = backend.videoCodecChoices()
        let index = 0
        for (let i = 0; i < codecChoices.length; ++i) {
            if (codecChoices[i].value === backend.videoCodec)
                index = i
        }
        codecBox.currentIndex = index
        // A saved codec this FFmpeg cannot encode falls back to the first one.
        if (codecChoices.length > 0 && codecChoices[index].value !== backend.videoCodec)
            backend.videoCodec = codecChoices[index].value
    }

    function openVideo(url, targetSize) {
        refreshFormatChoices()
        targetSizeMiB = targetSize
        startPosition = -1
        endPosition = -1
        validationText.text = ""
        backend.resetAudioTrackLevels()
        previewSource = url
        show()
        // Only valid once the window exists, because the frame size that the
        // clamp has to account for is decided by the window manager.
        backend.keepWindowOnScreen(trimWindow)
        raise()
        requestActivate()
        player.play()
    }

    onClosing: function(close) {
        audioMixerWindow.close()
        player.stop()
        synchronizeAudioPreviews(true)
        previewSource = ""
        backend.resetAudioTrackLevels()
    }

    // Follow the system default output device. The preview players now live
    // for as long as the track model, so without this an AudioOutput would
    // stay attached to whatever device was the default when it was created.
    MediaDevices {
        id: mediaDevices
    }

    AudioOutput {
        id: silentVideoAudioOutput
        muted: true
        volume: 0
    }

    MediaPlayer {
        id: player
        source: trimWindow.previewSource
        audioOutput: silentVideoAudioOutput
        videoOutput: videoOutput
        activeVideoTrack: backend.selectedVideoTrack
        activeAudioTrack: -1

        onPlaybackStateChanged: Qt.callLater(function() {
            trimWindow.synchronizeAudioPreviews(true)
            if (playbackState !== MediaPlayer.PlayingState)
                backend.resetAudioTrackLevels()
        })

        onErrorOccurred: function(error, errorString) {
            validationText.text = "動画を再生できません: " + errorString
        }
    }

    Instantiator {
        id: audioPreviewPlayers
        model: backend.audioTrackModel

        delegate: Item {
            id: audioPreview

            required property int trackIndex
            required property bool selected
            required property double gainDb
            property bool previewEnabled: selected
                                          && (backend.monitoredAudioTrack < 0
                                              || backend.monitoredAudioTrack
                                                 === trackIndex)
            // MediaPlayer.activeAudioTrack does not always emit a change
            // notification when the backend switches tracks on its own, so a
            // binding that reads it can hold a stale value forever and leave
            // the output muted while audio is decoding. Record the accepted
            // state in a plain property instead; applyConfiguredTrack() is
            // already driven by every event that can change it.
            property bool trackReady: false
            visible: false

            function applyConfiguredTrack() {
                const configuredTrack = audioPreview.trackIndex
                if (!previewEnabled
                    || configuredTrack < 0
                    || trackPlayer.audioTracks.length <= configuredTrack) {
                    audioPreview.trackReady = false
                    return false
                }
                if (trackPlayer.activeAudioTrack !== configuredTrack) {
                    trackPlayer.activeAudioTrack = configuredTrack
                    levelMeter.reset()
                    backend.setAudioTrackLevelDb(configuredTrack, -60)
                }
                audioPreview.trackReady =
                    trackPlayer.activeAudioTrack === configuredTrack
                return audioPreview.trackReady
            }

            function synchronize(forcePosition) {
                if (!previewEnabled || trimWindow.previewSource.toString().length === 0) {
                    audioPreview.trackReady = false
                    trackPlayer.stop()
                    levelMeter.reset()
                    backend.setAudioTrackLevelDb(audioPreview.trackIndex, -60)
                    return
                }

                const ready = trackPlayer.mediaStatus === MediaPlayer.LoadedMedia
                           || trackPlayer.mediaStatus === MediaPlayer.BufferingMedia
                           || trackPlayer.mediaStatus === MediaPlayer.BufferedMedia
                           || trackPlayer.mediaStatus === MediaPlayer.StalledMedia
                if (!ready)
                    return

                // Some Qt multimedia backends restore audio track 0 while a
                // new source is loading. Never start audio until our explicit
                // track selection has been accepted by the backend.
                if (!applyConfiguredTrack())
                    return

                if (forcePosition || Math.abs(trackPlayer.position - player.position) > 120)
                    trackPlayer.position = player.position

                if (player.playbackState === MediaPlayer.PlayingState) {
                    if (trackPlayer.playbackState !== MediaPlayer.PlayingState)
                        trackPlayer.play()
                } else if (player.playbackState === MediaPlayer.PausedState) {
                    if (trackPlayer.playbackState !== MediaPlayer.PausedState)
                        trackPlayer.pause()
                } else {
                    trackPlayer.stop()
                    levelMeter.reset()
                }
            }

            onSelectedChanged: Qt.callLater(function() {
                audioPreview.synchronize(true)
            })
            onPreviewEnabledChanged: Qt.callLater(function() {
                audioPreview.synchronize(true)
            })

            AudioOutput {
                id: trackAudioOutput
                device: mediaDevices.defaultAudioOutput
                muted: !audioPreview.previewEnabled || !audioPreview.trackReady
                // AudioOutput.volume is a linear amplitude, so the mixer gain
                // converts straight from dB. 0 dB must stay unity: an extra
                // attenuation factor here would silently offset the preview
                // from the gain the encoder actually applies. Boosts above
                // 0 dB cannot be previewed because the scale stops at 1.0.
                volume: Math.max(0, Math.min(1,
                            Math.pow(10, audioPreview.gainDb / 20)))
            }

            AudioLevelMeter {
                id: levelMeter
                gainDb: audioPreview.gainDb
                onLevelDbChanged: backend.setAudioTrackLevelDb(
                                      audioPreview.trackIndex, levelDb)
                // Tell the backend once any media backend actually delivers
                // audio buffers, so the mixer can explain a flat waveform.
                onReceivingBuffersChanged: {
                    if (receivingBuffers)
                        backend.reportAudioMeteringAvailable()
                }
            }

            MediaPlayer {
                id: trackPlayer
                source: audioPreview.previewEnabled ? trimWindow.previewSource : ""
                audioOutput: trackAudioOutput
                audioBufferOutput: levelMeter
                activeVideoTrack: -1
                // Keep the default track active while the source is loading.
                // Once audioTracks is populated, applyConfiguredTrack()
                // switches to this player's assigned track before playback.
                activeAudioTrack: 0

                onAudioTracksChanged: Qt.callLater(function() {
                    audioPreview.applyConfiguredTrack()
                    audioPreview.synchronize(true)
                })

                onActiveAudioTrackChanged: {
                    if (activeAudioTrack !== audioPreview.trackIndex) {
                        levelMeter.reset()
                    }
                    Qt.callLater(function() {
                        audioPreview.applyConfiguredTrack()
                        audioPreview.synchronize(true)
                    })
                }

                onMediaStatusChanged: Qt.callLater(function() {
                    audioPreview.applyConfiguredTrack()
                    audioPreview.synchronize(true)
                })
            }

            Component.onDestruction: {
                levelMeter.reset()
                backend.setAudioTrackLevelDb(audioPreview.trackIndex, -60)
            }
        }
    }

    Timer {
        interval: 400
        repeat: true
        running: trimWindow.visible
                 && player.playbackState === MediaPlayer.PlayingState
        onTriggered: trimWindow.synchronizeAudioPreviews(false)
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 12
        spacing: 8

        Label {
            Layout.fillWidth: true
            text: "トリミングしない場合は、そのまま「エンコード」を押してください。"
            font.pixelSize: 13
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 6

            Button {
                text: player.playbackState === MediaPlayer.PlayingState ? "一時停止" : "再生"
                onClicked: {
                    if (player.playbackState === MediaPlayer.PlayingState)
                        player.pause()
                    else
                        player.play()
                }
            }

            Button {
                id: videoTrackButton
                visible: backend.videoTracks.length > 1
                enabled: !backend.busy && !backend.tracksLoading
                text: "ビデオトラック ▾"
                onClicked: videoTrackMenu.popup()

                Menu {
                    id: videoTrackMenu

                    Instantiator {
                        model: backend.videoTracks
                        delegate: MenuItem {
                            required property var modelData
                            text: modelData.label
                            checkable: true
                            checked: modelData.selected
                            onTriggered: backend.setSelectedVideoTrack(modelData.index)
                        }
                        onObjectAdded: function(index, object) {
                            videoTrackMenu.insertItem(index, object)
                        }
                        onObjectRemoved: function(index, object) {
                            videoTrackMenu.removeItem(object)
                        }
                    }
                }
            }

            Button {
                id: audioTrackButton
                visible: backend.audioTrackModel.count > 0
                enabled: !backend.busy && !backend.tracksLoading && !backend.analyzingAudio
                text: "音声トラック (" + backend.audioTrackModel.selectedCount
                      + "/" + backend.audioTrackModel.count + ") ▾"
                onClicked: audioTrackMenu.popup()

                ToolTip.visible: hovered
                ToolTip.text: "選択した音声はプレビューと出力の両方ですべて合成します。"

                Menu {
                    id: audioTrackMenu

                    Instantiator {
                        model: backend.audioTrackModel
                        delegate: MenuItem {
                            id: audioTrackMenuItem
                            required property int trackIndex
                            required property bool selected
                            required property string label
                            text: label
                            checkable: true
                            onTriggered: backend.setAudioTrackSelected(trackIndex, !selected)
                            // A user click writes `checked` directly, which
                            // would break a plain binding now that delegates
                            // survive model updates. Binding keeps it synced.
                            Binding on checked {
                                value: audioTrackMenuItem.selected
                            }
                        }
                        onObjectAdded: function(index, object) {
                            audioTrackMenu.insertItem(index, object)
                        }
                        onObjectRemoved: function(index, object) {
                            audioTrackMenu.removeItem(object)
                        }
                    }

                    MenuSeparator { }

                    MenuItem {
                        text: "音量ミキサーを開く…"
                        onTriggered: trimWindow.openAudioMixer()
                    }
                }
            }

            Button {
                visible: backend.audioTrackModel.count > 0
                enabled: !backend.busy
                text: "ミキサー"
                onClicked: trimWindow.openAudioMixer()
            }

            Label {
                visible: backend.tracksLoading
                text: "トラック解析中…"
                font.pixelSize: 11
                opacity: 0.7
            }

            Item { Layout.fillWidth: true }
        }

        RowLayout {
            Layout.fillWidth: true

            Button {
                text: "開始位置に設定"
                onClicked: {
                    trimWindow.startPosition = player.position
                    if (trimWindow.endPosition >= 0 && trimWindow.endPosition <= trimWindow.startPosition)
                        trimWindow.endPosition = -1
                }
            }

            Label {
                text: "開始位置: " + (trimWindow.startPosition < 0 ? "未設定" : formatTime(trimWindow.startPosition))
            }

            Item { Layout.fillWidth: true }
        }

        RowLayout {
            Layout.fillWidth: true

            Button {
                text: "終了位置に設定"
                onClicked: {
                    if (trimWindow.startPosition < 0) {
                        validationText.text = "先に開始位置を設定してください。"
                        return
                    }
                    if (player.position <= trimWindow.startPosition) {
                        validationText.text = "終了位置は開始位置より後に設定してください。"
                        return
                    }
                    trimWindow.endPosition = player.position
                    validationText.text = ""
                }
            }

            Label {
                text: "終了位置: " + (trimWindow.endPosition < 0 ? "未設定" : formatTime(trimWindow.endPosition))
            }

            Item { Layout.fillWidth: true }
        }

        Slider {
            id: seekSlider
            Layout.fillWidth: true
            from: 0
            to: Math.max(1, player.duration)
            value: player.position
            onMoved: {
                player.position = value
                trimWindow.synchronizeAudioPreviews(true)
            }
        }

        Label {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignRight
            text: formatTime(player.position) + " / " + formatTime(player.duration)
            font.pixelSize: 11
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: true
            color: "#111111"
            border.color: trimWindow.palette.mid

            VideoOutput {
                id: videoOutput
                anchors.fill: parent
                anchors.margins: 1
                fillMode: VideoOutput.PreserveAspectFit
            }
        }

        Label {
            id: validationText
            Layout.fillWidth: true
            color: trimWindow.palette.window.hslLightness < 0.5 ? "#ff8a8a" : "#b00020"
            wrapMode: Text.WordWrap
            visible: text.length > 0
        }

        GroupBox {
            Layout.fillWidth: true
            title: "出力設定"

            GridLayout {
                anchors.fill: parent
                columns: 2
                columnSpacing: 12
                rowSpacing: 8

                Label { text: "ファイル形式:" }
                ComboBox {
                    id: formatBox
                    Layout.fillWidth: true
                    model: trimWindow.formatChoices
                    textRole: "text"
                    valueRole: "value"
                    onActivated: {
                        backend.outputFormat = currentValue
                        trimWindow.refreshCodecChoices()
                    }
                }

                Label { text: "コーデック:" }
                ComboBox {
                    id: codecBox
                    Layout.fillWidth: true
                    model: trimWindow.codecChoices
                    textRole: "text"
                    valueRole: "value"
                    onActivated: backend.videoCodec = currentValue
                }

                Label { text: "変換方法:" }
                ComboBox {
                    id: rateModeBox
                    Layout.fillWidth: true
                    textRole: "text"
                    valueRole: "value"
                    enabled: ["gif", "prores", "mjpeg"].indexOf(backend.videoCodec) < 0
                    model: [
                        { value: "size", text: "ファイルサイズを指定" },
                        { value: "quality", text: "画質を指定 (サイズは映像次第)" },
                        { value: "bitrate", text: "映像ビットレートを指定" }
                    ]
                    currentIndex: Math.max(0, ["size", "quality", "bitrate"].indexOf(backend.effectiveRateMode))
                    onActivated: backend.rateMode = currentValue
                }

                Label {
                    text: "目標サイズ:"
                    visible: backend.effectiveRateMode === "size"
                }
                RowLayout {
                    visible: backend.effectiveRateMode === "size"
                    spacing: 6
                    SpinBox {
                        from: 1
                        to: 4096
                        editable: true
                        value: trimWindow.targetSizeMiB
                        onValueModified: trimWindow.targetSizeMiB = value
                    }
                    Label { text: "MB" }
                }

                Label {
                    text: "画質:"
                    visible: backend.effectiveRateMode === "quality"
                }
                ComboBox {
                    id: qualityPresetBox
                    Layout.fillWidth: true
                    visible: backend.effectiveRateMode === "quality"
                    textRole: "text"
                    valueRole: "value"
                    model: [
                        { value: "high", text: "品質重視 (" + trimWindow.qualityUnit + " " + backend.presetCrf(backend.videoCodec, "high") + ")" },
                        { value: "standard", text: "標準 (" + trimWindow.qualityUnit + " " + backend.presetCrf(backend.videoCodec, "standard") + ")" },
                        { value: "fast", text: "速度重視 (" + trimWindow.qualityUnit + " " + backend.presetCrf(backend.videoCodec, "fast") + ")" },
                        { value: "custom", text: "カスタム" }
                    ]
                    currentIndex: Math.max(0, ["high", "standard", "fast", "custom"].indexOf(backend.qualityPreset))
                    onActivated: {
                        if (currentValue === "custom" && backend.qualityPreset !== "custom") {
                            // Start the custom value from what was selected.
                            backend.customCrf = backend.effectiveCrf()
                        }
                        backend.qualityPreset = currentValue
                    }
                }

                Label {
                    text: trimWindow.qualityUnit + " の値:"
                    visible: backend.effectiveRateMode === "quality" && backend.qualityPreset === "custom"
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    visible: backend.effectiveRateMode === "quality" && backend.qualityPreset === "custom"
                    spacing: 2

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10

                        Slider {
                            id: crfSlider
                            Layout.fillWidth: true
                            from: backend.crfMinimum(backend.videoCodec)
                            to: backend.crfMaximum(backend.videoCodec)
                            stepSize: 1
                            snapMode: Slider.SnapAlways
                            value: Math.min(Math.max(backend.customCrf, from), to)
                            onMoved: backend.customCrf = Math.round(value)
                        }

                        Label {
                            Layout.preferredWidth: 28
                            horizontalAlignment: Text.AlignRight
                            text: Math.round(crfSlider.value)
                            font.bold: true
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true

                        Label {
                            text: "◀ 高画質・ファイル大 (" + crfSlider.from + ")"
                            font.pixelSize: 11
                            opacity: 0.75
                        }
                        Item { Layout.fillWidth: true }
                        Label {
                            text: "低画質・ファイル小 (" + crfSlider.to + ") ▶"
                            font.pixelSize: 11
                            opacity: 0.75
                        }
                    }

                    Label {
                        Layout.fillWidth: true
                        text: backend.crfRecommendation(backend.videoCodec)
                        wrapMode: Text.WordWrap
                        font.pixelSize: 11
                        color: trimWindow.palette.window.hslLightness < 0.5 ? "#81c784" : "#2e7d32"
                    }
                }

                Label {
                    text: "映像ビットレート:"
                    visible: backend.effectiveRateMode === "bitrate"
                }
                RowLayout {
                    visible: backend.effectiveRateMode === "bitrate"
                    spacing: 6
                    SpinBox {
                        from: 100
                        to: 200000
                        stepSize: 100
                        editable: true
                        value: backend.customVideoBitrateKbps
                        onValueModified: backend.customVideoBitrateKbps = value
                    }
                    Label { text: "kbps" }
                }
            }
        }

        Label {
            Layout.fillWidth: true
            wrapMode: Text.WordWrap
            font.pixelSize: 11
            opacity: 0.75
            text: backend.effectiveRateMode === "quality"
                  ? "画質を一定に保って変換します。数値は小さいほど高画質 (大きいファイル) で、ファイルサイズは動画の内容によって変わります。品質重視は低速、速度重視は高速なエンコード設定も使います。"
                  : backend.effectiveRateMode === "bitrate"
                    ? "映像を指定のビットレートで変換します。ファイルサイズは (映像 + 音声ビットレート) × 再生時間が目安です。"
                    : "目標のファイルサイズに収まるよう、映像ビットレートを自動で決めます。"
        }

        CheckBox {
            id: preferHardwareEncoder
            text: "可能であれば GPU エンコードを使用する"
            checked: true

            ToolTip.visible: hovered
            ToolTip.text: "利用できない場合は自動的に CPU エンコードへ切り替えます。"
        }

        CheckBox {
            id: deleteCacheAfterEncoding
            text: "エンコード完了後に一時ファイルを削除する"
            checked: false
            enabled: trimWindow.startPosition >= 0 && trimWindow.endPosition >= 0

            ToolTip.visible: hovered
            ToolTip.text: "トリミング範囲を指定した場合に作成される一時 MKV が対象です。"
        }

        Label {
            Layout.fillWidth: true
            text: "一時ファイルは、指定したトリミング範囲と選択トラックを再エンコードせずに保存した無劣化 MKV です。元動画と同じフォルダーに保存されます。"
            wrapMode: Text.WordWrap
            font.pixelSize: 11
            opacity: 0.75
        }

        RowLayout {
            Layout.fillWidth: true

            Item { Layout.fillWidth: true }

            Button {
                text: "キャンセル"
                onClicked: trimWindow.close()
            }

            Button {
                text: "エンコード"
                highlighted: true
                enabled: !backend.tracksLoading && !backend.analyzingAudio
                onClicked: {
                    const hasStart = trimWindow.startPosition >= 0
                    const hasEnd = trimWindow.endPosition >= 0
                    if (hasStart !== hasEnd) {
                        validationText.text = "トリミングする場合は開始位置と終了位置の両方を設定してください。"
                        return
                    }
                    if (hasStart && trimWindow.endPosition <= trimWindow.startPosition) {
                        validationText.text = "終了位置は開始位置より後に設定してください。"
                        return
                    }

                    player.stop()
                    backend.encode(trimWindow.targetSizeMiB,
                                   hasStart ? Math.round(trimWindow.startPosition) : -1,
                                   hasEnd ? Math.round(trimWindow.endPosition) : -1,
                                   preferHardwareEncoder.checked,
                                   deleteCacheAfterEncoding.checked)
                    trimWindow.close()
                }
            }
        }
    }

    AudioMixerWindow {
        id: audioMixerWindow
        previewPlaying: player.playbackState === MediaPlayer.PlayingState
        // Drives the playhead over the file-based waveforms, so seeking here
        // moves the marker in the mixer.
        mediaPosition: player.position
        mediaDuration: player.duration
        trimStart: trimWindow.startPosition
        trimEnd: trimWindow.endPosition
        onXChanged: trimWindow.undockMixerIfUserMoved()
        onYChanged: trimWindow.undockMixerIfUserMoved()
    }

    function formatTime(milliseconds) {
        if (!Number.isFinite(milliseconds) || milliseconds < 0)
            milliseconds = 0
        const totalSeconds = Math.floor(milliseconds / 1000)
        const hours = Math.floor(totalSeconds / 3600)
        const minutes = Math.floor((totalSeconds % 3600) / 60)
        const seconds = totalSeconds % 60
        return String(hours).padStart(2, "0") + ":"
             + String(minutes).padStart(2, "0") + ":"
             + String(seconds).padStart(2, "0")
    }
}

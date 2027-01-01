import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

ApplicationWindow {
    id: win
    width: 1120
    height: 700
    minimumWidth: 640
    minimumHeight: 420
    visible: true
    title: "Mural"
    color: theme.background

    Material.theme: theme.light ? Material.Light : Material.Dark
    Material.accent: theme.accent
    Material.background: theme.background
    Material.foreground: theme.foreground

    readonly property bool rightToLeft: Qt.application.layoutDirection === Qt.RightToLeft
    readonly property bool narrow: width < 940

    Shortcut { sequence: "?"; onActivated: help.opened ? help.close() : help.open() }
    Shortcut { sequence: "Q"; onActivated: Qt.quit() }
    Shortcut { sequence: "Space"; onActivated: backend.another() }
    Shortcut { sequence: "Left"; onActivated: backend.back() }
    Shortcut { sequence: "Right"; onActivated: backend.forward() }
    Shortcut { sequence: "Ctrl+Z"; onActivated: backend.back() }
    Shortcut { sequence: "Ctrl+Shift+Z"; onActivated: backend.forward() }
    Shortcut { sequence: "S"; onActivated: backend.save() }
    Shortcut { sequence: "W"; onActivated: backend.setAsWallpaper() }
    Shortcut { sequence: "1"; onActivated: backend.style = 0 }
    Shortcut { sequence: "2"; onActivated: backend.style = 1 }
    Shortcut { sequence: "3"; onActivated: backend.style = 2 }
    Shortcut { sequence: "4"; onActivated: backend.style = 3 }
    Shortcut { sequence: "5"; onActivated: backend.style = 4 }
    Shortcut { sequence: "6"; enabled: backend.hasPlaces; onActivated: backend.style = 5 }

    // Right-to-left languages mirror the window; the Translator sets the
    // application's layout direction.
    Item {
        anchors.fill: parent
        LayoutMirroring.enabled: win.rightToLeft
        LayoutMirroring.childrenInherit: true

        ColumnLayout {
            anchors.fill: parent
            spacing: 0

            // The whole wallpaper, in the shape of the screen it is for.
            Item {
                id: room
                Layout.fillWidth: true
                Layout.fillHeight: true

                readonly property real shape: backend.wallpaperSize.width / backend.wallpaperSize.height
                readonly property int wide: Math.round(Math.min(width, height * shape))
                readonly property int high: Math.round(wide / shape)
                readonly property real dots: Screen.devicePixelRatio

                function show() { backend.showAt(Math.round(wide * dots), Math.round(high * dots)) }
                onWideChanged: show()
                onHighChanged: show()
                onDotsChanged: show()

                Image {
                    objectName: "picture"
                    anchors.centerIn: parent
                    width: room.wide
                    height: room.high
                    source: backend.source
                    cache: false
                    // The last picture stays until the next one is there.
                    retainWhileLoading: true
                }

                MouseArea {
                    anchors.fill: parent
                    onClicked: backend.another()
                }

                Label {
                    objectName: "message"
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 20
                    width: Math.min(implicitWidth, parent.width - 40)
                    visible: text !== ""
                    text: backend.saving ? qsTr("Painting it for your screen…") : backend.message
                    elide: Text.ElideMiddle
                    padding: 12
                    background: Rectangle {
                        color: theme.background
                        border.color: theme.colors.selection
                        radius: theme.radius
                    }
                }
            }

            // Side by side, or one above the other where the window is narrow.
            GridLayout {
                Layout.fillWidth: true
                Layout.margins: 12
                columns: win.narrow ? 1 : 2
                columnSpacing: 4
                rowSpacing: 0

                RowLayout {
                    spacing: 4

                    Repeater {
                        model: [qsTr("Silk"), qsTr("Ridges"), qsTr("Contours"), qsTr("Waves"), qsTr("Bloom")]
                            .concat(backend.hasPlaces ? [qsTr("Places")] : [])
                        delegate: Button {
                            id: styleButton
                            required property int index
                            required property string modelData
                            readonly property bool current: backend.style === index
                            objectName: "style" + index
                            flat: true
                            focusPolicy: Qt.NoFocus
                            Material.roundedScale: theme.radius
                            leftPadding: 12
                            rightPadding: 12
                            onClicked: backend.style = index
                            contentItem: Label {
                                text: styleButton.modelData
                                color: styleButton.current ? theme.accent : theme.foreground
                                font.bold: styleButton.current
                                horizontalAlignment: Text.AlignHCenter
                                verticalAlignment: Text.AlignVCenter
                            }
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 4

                    Label {
                        objectName: "facts"
                        Layout.fillWidth: true
                        Layout.leftMargin: 12
                        Layout.rightMargin: 12
                        horizontalAlignment: Text.AlignRight
                        elide: Text.ElideRight
                        opacity: 0.75
                        text: backend.place || qsTr("No. %1, painted in %2 ms")
                            .arg(backend.number.toLocaleString(Qt.locale(), 'f', 0))
                            .arg(backend.milliseconds.toLocaleString(Qt.locale(), 'f', 0))
                    }

                    Button {
                        objectName: "save"
                        text: qsTr("Save")
                        flat: true
                        enabled: !backend.saving
                        focusPolicy: Qt.NoFocus
                        Material.roundedScale: theme.radius
                        onClicked: backend.save()
                    }
                    Button {
                        id: wallpaperButton
                        objectName: "wallpaper"
                        text: qsTr("Set as wallpaper")
                        highlighted: true
                        enabled: !backend.saving
                        focusPolicy: Qt.NoFocus
                        Material.roundedScale: theme.radius
                        onClicked: backend.setAsWallpaper()
                        // A highlighted button colors its caption by Material's own
                        // rule, not Material.foreground, so it can't read on every accent.
                        contentItem: Label {
                            text: wallpaperButton.text
                            font: wallpaperButton.font
                            color: theme.accentForeground
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                        }
                    }
                }
            }
        }
    }

    Popup {
        id: help
        objectName: "help"
        anchors.centerIn: Overlay.overlay
        modal: true
        focus: true
        padding: 24
        // Material's veil is light on a dark theme, and hides the picture.
        Overlay.modal: Rectangle { color: Qt.alpha("black", 0.5) }
        background: Rectangle {
            color: theme.background
            border.color: theme.colors.selection
            radius: theme.radius
        }

        ColumnLayout {
            spacing: 8
            // A popup is not an Item and doesn't inherit the window's
            // mirroring, so its content opts in.
            LayoutMirroring.enabled: win.rightToLeft
            LayoutMirroring.childrenInherit: true

            Repeater {
                model: [
                    { keys: "Space", action: qsTr("Paint another one") },
                    { keys: backend.hasPlaces ? "1 – 6" : "1 – 5", action: qsTr("Change the style") },
                    { keys: "← →", action: qsTr("Go back and forward") },
                    { keys: "W", action: qsTr("Set as wallpaper") },
                    { keys: "S", action: qsTr("Save in your pictures") },
                    { keys: "?", action: qsTr("Show or hide the shortcuts") },
                    { keys: "Q", action: qsTr("Quit") }
                ]
                delegate: RowLayout {
                    required property var modelData
                    spacing: 24

                    Label {
                        Layout.preferredWidth: 64
                        text: modelData.keys
                        color: theme.accent
                        font.bold: true
                    }
                    Label { text: modelData.action }
                }
            }
        }
    }
}

import QtQuick
import QtQuick.Layouts
import Caelestia.Config
import qs.components
import qs.services

StyledRect {
    id: card
    required property ScreenState screenState
    implicitHeight: 52
    radius: Tokens.rounding.large
    color: button.containsMouse ? Colours.palette.m3secondaryContainer : Colours.tPalette.m3surfaceContainer
    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: Tokens.padding.large
        anchors.rightMargin: Tokens.padding.large
        spacing: Tokens.spacing.medium
        MaterialIcon { text: "ac_unit"; color: Colours.palette.m3primary; fontStyle: Tokens.font.icon.large }
        StyledText { Layout.fillWidth: true; text: "Виджеты и снег"; font: Tokens.font.body.medium; elide: Text.ElideRight }
        MaterialIcon { text: "chevron_right"; color: Colours.palette.m3primary; fontStyle: Tokens.font.icon.large }
    }
    MouseArea {
        id: button
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: {
            ShellState.shellRoot.desktopSettings()
            card.screenState.utilities = false
            card.screenState.sidebar = false
        }
    }
}

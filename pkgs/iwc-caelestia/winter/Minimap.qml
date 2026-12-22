pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Wayland

PanelWindow {
    id: map
    required property var monitor
    required property var clients
    required property color accent
    required property int corner
    readonly property real zoom: monitor?.camera[2] ?? 1
    readonly property var view: monitor ? [
        monitor.camera[0]+monitor.x/zoom, monitor.camera[1]+monitor.y/zoom,
        monitor.width/zoom, monitor.height/zoom
    ] : [0,0,1,1]
    // Use the union with the viewport so the camera stays visible in empty space.
    readonly property var bounds: {
        let [left,top,w,h]=view
        let right=left+w, bottom=top+h
        for (const c of clients) {
            const [x,y,width,height]=c.geometry
            left=Math.min(x,left)
            top=Math.min(y,top)
            right=Math.max(x+width,right)
            bottom=Math.max(y+height,bottom)
        }
        return [left,top,right-left,bottom-top]
    }

    implicitWidth: 232
    implicitHeight: 150
    anchors { right: corner%2===1; left: corner%2===0; top: corner<2; bottom: corner>=2 }
    margins { left: 18; right: 18; top: 18; bottom: 18 }
    WlrLayershell.namespace: "caelestia-iwc-minimap"
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    color: "transparent"

    Rectangle {
        anchors.fill: parent
        color: "#e51c1b29"
        border.color: "#42e3e1ff"
        radius: 19

        Item {
            id: plot
            anchors { fill: parent; margins: 13; bottomMargin: 33 }
            readonly property real unit: Math.min(width/map.bounds[2],height/map.bounds[3])
            readonly property real dx: (width-map.bounds[2]*unit)/2-map.bounds[0]*unit
            readonly property real dy: (height-map.bounds[3]*unit)/2-map.bounds[1]*unit
            readonly property var hovered: {
                for (let i=0;i<tiles.count;i++) {
                    const tile=tiles.itemAt(i)
                    if (tile?.hovered) return tile.client
                }
                return null
            }
            Canvas {
                anchors.fill: parent
                onPaint: {
                    const ctx=getContext("2d")
                    ctx.fillStyle="#35e2e3ff"
                    for (let x=2;x<width;x+=12)
                        for (let y=2;y<height;y+=12) ctx.fillRect(x,y,1,1)
                }
            }
            Repeater {
                id: tiles
                model: map.clients.length
                Rectangle {
                    id: tile
                    required property int index
                    readonly property var client: map.clients[index]
                    readonly property var rect: client?.geometry ?? [0,0,0,0]
                    readonly property bool hovered: hit.containsMouse
                    x: plot.dx+rect[0]*plot.unit
                    y: plot.dy+rect[1]*plot.unit
                    z: index+1
                    width: Math.max(4,rect[2]*plot.unit)
                    height: Math.max(4,rect[3]*plot.unit)
                    radius: Math.min(5,width/5,height/5)
                    color: hovered ? "#fffaff" : client?.focused ? map.accent : "#696880"
                    border.color: client?.urgent ? "#ffac98" : "#b5b4ce"
                    Image {
                        readonly property string app: tile.client?.appId ?? ""
                        readonly property string icon: app ? Quickshell.iconPath(DesktopEntries.heuristicLookup(app)?.icon || app,true) : ""
                        anchors.centerIn: parent
                        width: 16; height: 16
                        sourceSize: Qt.size(32,32)
                        visible: parent.width>=24 && parent.height>=24
                        source: visible ? icon : ""
                    }
                    MouseArea {
                        id: hit
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: if (tile.client) Quickshell.execDetached(["iwcctl","focus",String(tile.client.id)])
                    }
                }
            }
            Rectangle {
                x: plot.dx+map.view[0]*plot.unit
                y: plot.dy+map.view[1]*plot.unit
                width: Math.max(3,map.view[2]*plot.unit)
                height: Math.max(3,map.view[3]*plot.unit)
                z: tiles.count+1
                radius: 5
                color: "#0ff7fcff"
                border.width: 2
                border.color: "#fbfbff"
            }
        }
        Text {
            anchors { left: parent.left; leftMargin: 15; right: percent.left; rightMargin: 8; verticalCenter: percent.verticalCenter }
            text: plot.hovered?.title || plot.hovered?.appId || "Холст"
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: "#f0efff"
            font.pixelSize: 12
            font.weight: Font.Medium
        }
        Text {
            id: percent
            anchors { right: parent.right; rightMargin: 15; bottom: parent.bottom; bottomMargin: 9 }
            text: Math.round(map.zoom*100)+"%"
            color: map.accent
            font.pixelSize: 12
            font.weight: Font.DemiBold
        }
    }
}

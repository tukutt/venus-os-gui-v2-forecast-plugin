/*
** FlowNode — one circle of the energy-flow diagram: icon, main value,
** optional caption inside, name below. Centred on (centerX, centerY).
*/

import QtQuick
import Victron.GuiPlugins

Item {
	id: node

	property real centerX
	property real centerY
	property real diameter: 96
	property color accent: PluginPalette.color_font_primary
	property url iconSource
	property string name
	// Main value (W), shown with PluginQuantityLabel. NaN shows "--".
	property real power: NaN
	property int unit: PluginUnit.Watt
	// Optional text under the value, e.g. "48 %" or "Export".
	property string caption
	property color captionColor: PluginPalette.color_font_secondary

	x: centerX - width / 2
	y: centerY - diameter / 2
	width: Math.max(diameter, nameLabel.implicitWidth)
	height: diameter + nameLabel.implicitHeight + 4

	Rectangle {
		id: circle
		anchors.horizontalCenter: parent.horizontalCenter
		width: node.diameter
		height: node.diameter
		radius: width / 2
		color: Qt.tint(PluginPalette.color_background_secondary, Qt.alpha(node.accent, 0.12))
		border.color: node.accent
		border.width: 2

		Column {
			anchors.centerIn: parent
			spacing: 0

			PluginIconImage {
				anchors.horizontalCenter: parent.horizontalCenter
				width: Math.round(node.diameter * 0.28)
				height: width
				source: node.iconSource
			}
			PluginQuantityLabel {
				anchors.horizontalCenter: parent.horizontalCenter
				value: node.power
				unit: node.unit
				fontSize: node.diameter >= 90 ? PluginPalette.font_size_medium : PluginPalette.font_size_small
			}
			PluginLabel {
				anchors.horizontalCenter: parent.horizontalCenter
				visible: text.length > 0
				text: node.caption
				color: node.captionColor
				fontSize: PluginPalette.font_size_small
			}
		}
	}

	PluginLabel {
		id: nameLabel
		anchors.top: circle.bottom
		anchors.topMargin: 4
		anchors.horizontalCenter: parent.horizontalCenter
		text: node.name
		color: PluginPalette.color_font_secondary
		fontSize: PluginPalette.font_size_small
	}
}

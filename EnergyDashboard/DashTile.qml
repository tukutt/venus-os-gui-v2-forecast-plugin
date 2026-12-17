/*
** DashTile — a rounded box with an icon + title header. Items declared inside
** are stacked in a column below the header, at the tile's inner width.
*/

import QtQuick
import Victron.GuiPlugins

Rectangle {
	id: tile

	default property alias content: body.data
	property string title
	property url iconSource
	property color accent: PluginPalette.color_font_primary
	readonly property real innerWidth: width - 2 * padding
	property real padding: 12

	implicitHeight: header.height + body.implicitHeight + 3 * padding
	radius: 8
	color: PluginPalette.color_background_secondary

	Row {
		id: header
		x: tile.padding
		y: tile.padding
		spacing: 8

		PluginIconImage {
			anchors.verticalCenter: parent.verticalCenter
			width: 20
			height: 20
			source: tile.iconSource
			visible: tile.iconSource.toString().length > 0
		}
		PluginLabel {
			anchors.verticalCenter: parent.verticalCenter
			text: tile.title
			color: tile.accent
		}
	}

	Column {
		id: body
		x: tile.padding
		y: header.y + header.height + tile.padding
		width: tile.innerWidth
		spacing: 6
	}
}

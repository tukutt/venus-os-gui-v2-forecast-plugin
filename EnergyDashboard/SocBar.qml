/*
** SocBar — horizontal state-of-charge bar, with an optional target marker
** (e.g. an EV's charge limit).
*/

import QtQuick
import Victron.GuiPlugins

Rectangle {
	id: bar

	property real soc: NaN        // 0..100
	property real target: NaN     // 0..100, NaN = no marker
	property color accent: PluginPalette.color_success

	width: parent ? parent.width : 0
	height: 10
	radius: 5
	color: Qt.tint(PluginPalette.color_background_primary, Qt.alpha(bar.accent, 0.25))

	Rectangle {
		width: isNaN(bar.soc) ? 0 : parent.width * Math.max(0, Math.min(bar.soc, 100)) / 100
		height: parent.height
		radius: parent.radius
		color: bar.accent
	}

	Rectangle {
		visible: !isNaN(bar.target)
		x: parent.width * Math.max(0, Math.min(bar.target, 100)) / 100 - width / 2
		y: -3
		width: 2
		height: parent.height + 6
		color: PluginPalette.color_font_primary
	}
}

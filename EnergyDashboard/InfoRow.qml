/*
** InfoRow — "label ........ value" line used inside a DashTile.
** Give either `value` + `unit` (drawn with PluginQuantityLabel, which scales
** W → kW like the rest of the GUI), or `text` for a plain value.
*/

import QtQuick
import Victron.GuiPlugins

Item {
	id: row

	property string label
	property real value: NaN
	property int unit: PluginUnit.None
	property int decimals: -1
	property string text
	property color valueColor: PluginPalette.color_font_primary

	width: parent ? parent.width : 0
	implicitHeight: Math.max(labelItem.implicitHeight, quantity.implicitHeight, plain.implicitHeight)

	PluginLabel {
		id: labelItem
		anchors.left: parent.left
		anchors.verticalCenter: parent.verticalCenter
		// Leave room for the value; long labels end with "…".
		width: Math.max(0, row.width - (quantity.visible ? quantity.implicitWidth : plain.implicitWidth) - 8)
		elide: Text.ElideRight
		text: row.label
		color: PluginPalette.color_font_secondary
		fontSize: PluginPalette.font_size_small
	}
	PluginQuantityLabel {
		id: quantity
		visible: row.text.length === 0
		anchors.right: parent.right
		anchors.verticalCenter: parent.verticalCenter
		value: row.value
		unit: row.unit
		decimals: row.decimals
		valueColor: row.valueColor
		fontSize: PluginPalette.font_size_small
	}
	PluginLabel {
		id: plain
		visible: row.text.length > 0
		anchors.right: parent.right
		anchors.verticalCenter: parent.verticalCenter
		text: row.text
		color: row.valueColor
		fontSize: PluginPalette.font_size_small
	}
}

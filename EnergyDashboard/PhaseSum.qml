/*
** PhaseSum — sum of the L1..L3 power of one system AC path, such as
** "/Ac/Grid" → /Ac/Grid/L1/Power + /Ac/Grid/L2/Power + /Ac/Grid/L3/Power.
** Phases without a value are ignored, so single-phase systems work too.
*/

import QtQuick
import Victron.GuiPlugins

QtObject {
	id: root

	property string prefix
	property string serviceType: "system"

	readonly property bool valid: l1.valid || l2.valid || l3.valid
	readonly property real total: (l1.valid ? l1.value : 0)
		+ (l2.valid ? l2.value : 0)
		+ (l3.valid ? l3.value : 0)

	readonly property PluginDataItem l1: PluginDataItem {
		serviceType: root.serviceType
		path: root.prefix + "/L1/Power"
	}
	readonly property PluginDataItem l2: PluginDataItem {
		serviceType: root.serviceType
		path: root.prefix + "/L2/Power"
	}
	readonly property PluginDataItem l3: PluginDataItem {
		serviceType: root.serviceType
		path: root.prefix + "/L3/Power"
	}
}

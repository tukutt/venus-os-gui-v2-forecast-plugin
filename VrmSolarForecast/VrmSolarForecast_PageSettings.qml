/*
** VrmSolarForecast — Venus OS GUIv2 plugin.
** Entry page registered under Settings → Integrations.
**
** V1 (smoke test): one direct call to vrmapi.victronenergy.com/stats?type=forecast
** and we show the 48 h kWh total. Token + installation ID come from .env via
** placeholder substitution in scripts/deploy.sh — they are NEVER committed.
*/

import QtQuick
import QtQuick.Layouts
import Victron.VenusOS

Page {
	id: root

	//% "Solar Forecast"
	title: qsTrId("vrmsolarforecast_page_title")

	// Replaced at deploy time by sed in scripts/deploy.sh from .env values.
	// The literal "@VRM_..._@" markers below should never reach the device.
	readonly property string vrmToken: "@VRM_TOKEN@"
	readonly property string vrmInstallationId: "@VRM_INSTALLATION_ID@"

	ForecastPanel {
		anchors.fill: parent
		anchors.margins: 12
		vrmToken: root.vrmToken
		vrmInstallationId: root.vrmInstallationId
	}
}

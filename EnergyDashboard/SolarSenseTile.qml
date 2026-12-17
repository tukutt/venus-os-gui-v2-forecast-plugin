/*
** SolarSenseTile — every meteo sensor (e.g. SolarSense 750): irradiance,
** PV cell temperature and the sensor's estimated yield for today.
*/

import QtQuick
import Victron.GuiPlugins

DashTile {
	id: tile

	required property EnergyData energy

	//% "Sunlight"
	title: qsTrId("energydashboard_sunlight")
	iconSource: Qt.resolvedUrl("icon_sun.svg")
	accent: PluginPalette.color_warning
	visible: energy.meteoSensors.count > 0

	Repeater {
		model: tile.energy.meteoSensors
		delegate: Column {
			id: sensor

			required property string name
			required property string serviceUid

			width: tile.innerWidth
			spacing: 4

			PluginDataItem { id: irradianceItem; uid: sensor.serviceUid + "/Irradiance" }
			PluginDataItem { id: cellTemperatureItem; uid: sensor.serviceUid + "/CellTemperature" }
			PluginDataItem { id: todaysYieldItem; uid: sensor.serviceUid + "/TodaysYield" }

			PluginLabel {
				visible: tile.energy.meteoSensors.count > 1
				text: sensor.name
				fontSize: PluginPalette.font_size_small
			}
			InfoRow {
				//% "Irradiance"
				label: qsTrId("energydashboard_irradiance")
				value: irradianceItem.valid ? irradianceItem.value : NaN
				unit: PluginUnit.WattsPerSquareMetre
				decimals: 0
			}
			InfoRow {
				visible: cellTemperatureItem.valid
				//% "Cell temperature"
				label: qsTrId("energydashboard_cell_temperature")
				text: cellTemperatureItem.valid ? cellTemperatureItem.value.toFixed(1) + " °C" : "--"
			}
			InfoRow {
				visible: todaysYieldItem.valid
				//% "Estimated yield today"
				label: qsTrId("energydashboard_todays_yield")
				value: todaysYieldItem.valid ? todaysYieldItem.value : NaN
				unit: PluginUnit.Energy_KiloWattHour
				decimals: 2
			}
		}
	}
}

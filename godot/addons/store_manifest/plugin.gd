@tool
extends EditorPlugin
## Meta's upload rules want head tracking marked as required, but Godot's OpenXR exporter
## writes required="false". Android's manifest merger ORs that flag, so declaring it true in
## the build template's main manifest wins.


class Exporter extends EditorExportPlugin:
	const MANIFEST := "res://android/build/src/main/AndroidManifest.xml"
	const LINE := "<uses-feature android:name=\"android.hardware.vr.headtracking\" android:required=\"true\" android:version=\"1\" />\n\n    "

	func _get_name() -> String:
		return "StoreManifest"

	func _export_begin(features: PackedStringArray, _is_debug: bool, _path: String, _flags: int) -> void:
		if not features.has("android"):
			return
		var text := FileAccess.get_file_as_string(MANIFEST)
		var at := text.find("<application")
		if at < 0 or text.contains("android.hardware.vr.headtracking"):
			return
		FileAccess.open(MANIFEST, FileAccess.WRITE).store_string(text.insert(at, LINE))


var exporter := Exporter.new()


func _enter_tree() -> void:
	add_export_plugin(exporter)


func _exit_tree() -> void:
	remove_export_plugin(exporter)

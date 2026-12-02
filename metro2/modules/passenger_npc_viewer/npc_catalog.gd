extends RefCounted
const MANIFEST: String = "res://assets/passengers/manifest.json"
const REGISTRY: String = "res://modules/passenger_npc_viewer/npc_registry.json"

func entries() -> Array[Dictionary]:
    var result: Array[Dictionary] = []
    var data = JSON.parse_string(FileAccess.get_file_as_string(MANIFEST))
    if data is Dictionary:
        var names: Dictionary = {"boy":"Мальчик","girl":"Девочка","elder-man":"Пожилой мужчина","elder-woman":"Пожилая женщина","man-casual":"Мужчина · футболка","man-shirt":"Мужчина · рубашка","man-jacket":"Мужчина · куртка","man-hoodie":"Мужчина · толстовка","woman-coat":"Женщина · пальто","woman-longhair":"Женщина · длинные волосы","woman-skirt":"Женщина · юбка","woman-suit":"Женщина · костюм"}
        for model in data.get("models",[]):
            var file: String = str(model.get("file",""))
            if not file.ends_with(".glb"): continue
            var id: String = file.trim_suffix(".glb").trim_suffix("-low")
            var kind: String = "Дети" if id in ["boy","girl"] else ("Женщины" if id.contains("woman") or id=="girl" else "Мужчины")
            result.append({"id":file.trim_suffix(".glb"),"name":str(names.get(id,id))+(" · LOD" if file.ends_with("-low.glb") else " · исходная"),"category":"Пассажиры","kind":kind,"resource":"res:/"+"/assets/passengers/"+file,"controller":"PassengerAgent / PassengerAnimator / PassengerBehaviour","role":"passenger","animations":model.get("animations",[]),"source":MANIFEST})
    var extra = JSON.parse_string(FileAccess.get_file_as_string(REGISTRY))
    if extra is Dictionary:
        for entry in extra.get("entries",[]):
            if entry is Dictionary and entry.has("id") and entry.has("resource"): result.append(entry)
    return result

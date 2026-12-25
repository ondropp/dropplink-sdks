package app.ondropp.dropplink

import org.json.JSONObject

/**
 * What you know about the logged-in user, for demographics, targeting and personalised messages
 * (`{{user.first_name}}`) on every channel. Only the fields you set are sent; [Builder.remove] clears one.
 *
 * You collect this data and your users' consent to it, and you are responsible for both. Turn user profiles on
 * for the app in the Dropplink dashboard first (that records your acceptance); until then the server ignores
 * them. Never send profiles of users under 18, and never sensitive data (health, religion, caste, sexuality,
 * politics, ID or bank numbers) in custom fields.
 *
 * ```
 * Dropplink.setProfile(
 *     DropplinkProfile.Builder(consentVersion = "2026-12-01")
 *         .name("Asha Rao").gender(DropplinkProfile.Gender.FEMALE).birthYear(1994)
 *         .city("Pune").language("hi").custom("tier", "gold")
 *         .build()
 * )
 * ```
 */
public class DropplinkProfile private constructor(internal val fields: JSONObject) {

    public enum class Gender(internal val wire: String) {
        FEMALE("female"),
        MALE("male"),
        NON_BINARY("non_binary"),
        OTHER("other"),
        PREFER_NOT_TO_SAY("prefer_not_to_say"),
    }

    /** Built-in fields [Builder.remove] can clear. */
    public enum class Field(internal val wire: String) {
        NAME("name"),
        GENDER("gender"),
        BIRTH_YEAR("birthYear"),
        CITY("city"),
        LANGUAGE("language"),
    }

    /**
     * [consentVersion] names the consent text the user agreed to, e.g. `"2026-12-01"`: required, it is how you
     * confirm you have their consent.
     */
    public class Builder(consentVersion: String) {
        private val fields = JSONObject().put("consentVersion", consentVersion.trim())
        private val custom = JSONObject()

        public fun name(name: String): Builder = apply { fields.put("name", name.trim()) }

        public fun gender(gender: Gender): Builder = apply { fields.put("gender", gender.wire) }

        /** The year only, never a full date of birth. */
        public fun birthYear(year: Int): Builder = apply { fields.put("birthYear", year) }

        public fun city(city: String): Builder = apply { fields.put("city", city.trim()) }

        /** ISO 639-1 code, e.g. `"hi"`. */
        public fun language(language: String): Builder = apply { fields.put("language", language.trim().lowercase()) }

        /** Up to 30 custom fields per user; keys snake_case (`favourite_category`); values text, numbers or booleans. */
        public fun custom(key: String, value: String): Builder = apply { custom.put(key, value) }

        public fun custom(key: String, value: Number): Builder = apply { custom.put(key, value) }

        public fun custom(key: String, value: Boolean): Builder = apply { custom.put(key, value) }

        public fun removeCustom(key: String): Builder = apply { custom.put(key, JSONObject.NULL) }

        public fun remove(field: Field): Builder = apply { fields.put(field.wire, JSONObject.NULL) }

        public fun build(): DropplinkProfile {
            val out = JSONObject(fields.toString())
            if (custom.length() > 0) out.put("custom", JSONObject(custom.toString()))
            return DropplinkProfile(out)
        }
    }
}

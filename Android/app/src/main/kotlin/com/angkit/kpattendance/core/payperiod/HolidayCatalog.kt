package com.angkit.kpattendance.core.payperiod

import com.angkit.kpattendance.core.util.IstTime
import kotlinx.serialization.Serializable

@Serializable
enum class HolidayKind(val label: String) {
    GAZETTED("Gazetted"),
    CAMPUS_OR_RESTRICTED("Campus / Restricted"),
    CUSTOM("Custom");

    val isGuaranteed: Boolean
        get() = this == GAZETTED
}

@Serializable
data class HolidayEntry(
    val dateString: String,
    val name: String,
    val kind: HolidayKind,
    val isEnabled: Boolean
)

/**
 * Built-in 2026-2027 holiday seed data matching KPAttendance iOS/macOS (`HolidayCatalog.swift`).
 */
object HolidayCatalog {
    val officialWorkingThirdSaturdays: Set<String> = setOf("20-03-2027")

    fun defaultEntries(): List<HolidayEntry> {
        val entries = mutableListOf<HolidayEntry>()

        val public2026 = listOf(
            "03-01-2026" to "Hazrat Ali Jayanti",
            "26-01-2026" to "Republic Day",
            "15-02-2026" to "Maha Shivaratri",
            "02-03-2026" to "Holika Dahan",
            "04-03-2026" to "Holi",
            "21-03-2026" to "Id-ul-Fitr",
            "26-03-2026" to "Ram Navami",
            "31-03-2026" to "Mahavir Jayanti",
            "03-04-2026" to "Good Friday",
            "14-04-2026" to "Dr. B.R. Ambedkar Jayanti",
            "01-05-2026" to "Buddha Purnima",
            "27-05-2026" to "Bakrid / Eid-Ul-Zuha",
            "26-06-2026" to "Muharram",
            "15-08-2026" to "Independence Day",
            "26-08-2026" to "Eid-E-Milad / Barawafat",
            "28-08-2026" to "Raksha Bandhan",
            "04-09-2026" to "Janmashtami",
            "02-10-2026" to "Mahatma Gandhi Jayanti",
            "19-10-2026" to "Dusshera (Maha Ashtami)",
            "20-10-2026" to "Dusshera (Maha Navami) / Vijayadashami",
            "08-11-2026" to "Deepawali",
            "09-11-2026" to "Govardhan Puja",
            "11-11-2026" to "Bhai Dooj / Chitragupt Jayanti",
            "24-11-2026" to "Guru Nanak Jayanti / Kartik Purnima",
            "25-12-2026" to "Christmas Day"
        )
        for ((date, name) in public2026) {
            entries += HolidayEntry(dateString = date, name = name, kind = HolidayKind.GAZETTED, isEnabled = true)
        }

        val public2027 = listOf(
            "14-01-2027" to "Makar Sankranti (UP)",
            "26-01-2027" to "Republic Day",
            "20-02-2027" to "Sant Ravidas Jayanti (UP)",
            "06-03-2027" to "Maha Shivratri",
            "10-03-2027" to "Id-ul-Fitr",
            "22-03-2027" to "Holi",
            "26-03-2027" to "Good Friday",
            "14-04-2027" to "Dr. B.R. Ambedkar Jayanti",
            "15-04-2027" to "Ram Navami",
            "19-04-2027" to "Mahavir Jayanti",
            "27-04-2027" to "Buddha Purnima",
            "17-05-2027" to "Bakrid / Eid-Ul-Zuha",
            "15-06-2027" to "Muharram (UP)",
            "15-08-2027" to "Independence Day",
            "17-08-2027" to "Raksha Bandhan",
            "02-10-2027" to "Mahatma Gandhi Jayanti",
            "25-12-2027" to "Christmas Day"
        )
        for ((date, name) in public2027) {
            entries += HolidayEntry(dateString = date, name = name, kind = HolidayKind.GAZETTED, isEnabled = true)
        }

        val campusAndRestricted = listOf(
            "23-12-2026" to "Winter Break / Chaudhary Charan Singh Jayanti",
            "24-12-2026" to "Winter Break / Christmas Eve",
            "26-12-2026" to "Christmas Vacation / Winter Break",
            "28-12-2026" to "Christmas Vacation / Winter Break",
            "29-12-2026" to "Christmas Vacation / Winter Break",
            "30-12-2026" to "Christmas Vacation / Winter Break",
            "31-12-2026" to "Christmas Vacation / Winter Break",
            "01-01-2027" to "Christmas Vacation / New Year's Day",
            "02-01-2027" to "Christmas Vacation / Winter Break",
            "16-11-2026" to "Virangana Uda Devi Shahid Diwas (Restricted)",
            "16-12-2026" to "Hazrat Khawaja Moinuddin Chishti Urs (Restricted)",
            "27-03-2027" to "Campus Holiday (Academic Calendar)",
            "24-05-2027" to "Faculty Vacation (May 24 - Jun 13)",
            "25-05-2027" to "Faculty Vacation",
            "26-05-2027" to "Faculty Vacation",
            "27-05-2027" to "Faculty Vacation"
        )

        val existing = entries.mapTo(HashSet()) { it.dateString }
        for ((date, name) in campusAndRestricted) {
            if (date !in existing) {
                entries += HolidayEntry(
                    dateString = date,
                    name = name,
                    kind = HolidayKind.CAMPUS_OR_RESTRICTED,
                    isEnabled = false
                )
            }
        }

        return entries.sortedBy {
            IstTime.parseDdMmYyyyStartOfDayMillis(it.dateString) ?: Long.MAX_VALUE
        }
    }
}

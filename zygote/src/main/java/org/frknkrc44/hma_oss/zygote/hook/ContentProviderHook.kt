package org.frknkrc44.hma_oss.zygote.hook

import android.annotation.SuppressLint
import android.content.AttributionSource
import android.content.ContentResolver
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.Binder
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import icu.nullptr.hidemyapplist.common.Utils.startsWithMultiple
import org.frknkrc44.hma_oss.zygote.util.CollectionUtils.firstOrNullWithType
import org.frknkrc44.hma_oss.zygote.util.ContentProviderUtils.getOverriddenDatabaseName
import org.frknkrc44.hma_oss.zygote.util.Logcat.logD
import org.frknkrc44.hma_oss.zygote.util.ServiceUtils
import org.frknkrc44.hma_oss.zygote.util.ZLUtils.dumpArgs
import org.frknkrc44.hma_oss.zygote.util.ZLUtils.setArgument
import org.frknkrc44.hma_oss.zygote.util.ZygoteConstants.CONTENT_PROVIDER_TRANSPORT_CLASS

class ContentProviderHook : IFrameworkHook {
    override val TAG = "ContentProviderHook"

    private companion object {
        // keys used between hook stages
        const val AUTHORITY_NAME = "settings"
        const val KEY_ID = "_id"
        const val KEY_NAME = "name"
        const val KEY_VALUE = "value"

        const val SHARED_DATA_CALLER = "caller"
        const val SHARED_DATA_DATABASE = "database"
        const val SHARED_DATA_ORIG_PROJ = "origProj"
        const val SHARED_DATA_SINGLE_NAME = "singleName"
        const val SHARED_DATA_HAS_SELECTION = "hasSelection"
    }

    @Suppress("UNCHECKED_CAST")
    override fun load() {
        hooker.apply {
            // This code is so messy that I AM barely able to handle
            hookBeforeNAfter(
                CONTENT_PROVIDER_TRANSPORT_CLASS,
                "query",
                hookBefore = hookBefore@{ _, frame, hookData ->
                    val args = frame.dumpArgs()
                    val caller = getCallingPackages(args).firstOrNull {
                        service.isAnySettingsReplacementsEnabled(it)
                    } ?: return@hookBefore

                    val uriIdx = args.indexOfFirst { it is Uri }
                    if (uriIdx < 0) return@hookBefore
                    val uri = args[uriIdx] as Uri

                    if (uri.authority != AUTHORITY_NAME) return@hookBefore

                    val segments = uri.pathSegments.ifEmpty { return@hookBefore }

                    val projection = args[uriIdx + 1] as? Array<String>
                    fun getNameFromArgs() = when (val arg = args[uriIdx + 2]) {
                        is Bundle -> arg.getString(ContentResolver.QUERY_ARG_SQL_SELECTION)?.let {
                            findNameMatchFromArgs(
                                it,
                                arg.getStringArray(
                                    ContentResolver.QUERY_ARG_SQL_SELECTION_ARGS) ?: emptyArray()
                            )
                        }
                        is String -> findNameMatchFromArgs(
                            arg,
                            (args.getOrNull(uriIdx + 3) as? Array<String>) ?: emptyArray()
                        )
                        else -> null
                    }

                    val hasSelection = selectsSettingsRows(args[uriIdx + 2])

                    val singleName = if (segments.size >= 2) {
                        segments[1]
                    } else {
                        getNameFromArgs()
                    }

                    hookData.sharedData[SHARED_DATA_CALLER] = caller
                    hookData.sharedData[SHARED_DATA_DATABASE] = segments[0]
                    hookData.sharedData[SHARED_DATA_ORIG_PROJ] = projection
                    hookData.sharedData[SHARED_DATA_SINGLE_NAME] = singleName
                    hookData.sharedData[SHARED_DATA_HAS_SELECTION] = hasSelection

                    logD(TAG) {
                        "@spoofSettings QUERY-b in $caller: $uri, ${projection.contentToString()}"
                    }

                    if (projection != null) {
                        frame.setArgument(uriIdx + 1, settingsProviderProjection(projection))
                    }
                },
                hookAfter = hookAfter@{ _, _, hookData ->
                    val result = hookData.result as? Cursor ?: return@hookAfter

                    val caller = hookData.sharedData[SHARED_DATA_CALLER] as? String ?: return@hookAfter
                    val database = hookData.sharedData[SHARED_DATA_DATABASE] as? String ?: return@hookAfter
                    val origProj = hookData.sharedData[SHARED_DATA_ORIG_PROJ] as? Array<String>
                        ?: Array(result.columnCount) { result.getColumnName(it) }
                    val singleName = hookData.sharedData[SHARED_DATA_SINGLE_NAME] as? String
                    val hasSelection = hookData.sharedData[SHARED_DATA_HAS_SELECTION] as? Boolean ?: false

                    val nameIdx = result.getColumnIndex(KEY_NAME)
                    val valueIdx = result.getColumnIndex(KEY_VALUE)
                    if (nameIdx < 0 || valueIdx < 0) return@hookAfter

                    val names = origProj.toList()
                    val rows = ArrayList<MutableList<Any?>>()

                    var filteredEntryCount = 0
                    val seenNames = HashSet<String>()
                    val hadRows = result.count > 0
                    result.use {
                        while (it.moveToNext()) {
                            val name = it.getString(nameIdx) ?: continue
                            seenNames.add(name)
                            val (replaced, spoofed) = resolveSetting(caller, database, name)
                            val outValue = if (replaced) {
                                logD(TAG) { "@spoofSettings SK_QUERY $name in $database replaced for $caller" }
                                filteredEntryCount++
                                spoofed
                            } else {
                                it.getString(valueIdx)
                            }

                            if (replaced && outValue == null) continue

                            rows.add(names.map { key ->
                                when (key) {
                                    KEY_NAME -> name
                                    KEY_VALUE -> outValue
                                    else -> resolveColumnValue(result, key)
                                }
                            }.toMutableList())
                        }
                    }

                    if (!hadRows && rows.isEmpty() && singleName != null) {
                        val (_, spoofed) = resolveSetting(caller, database, singleName)
                        if (spoofed != null) {
                            val id = if (KEY_ID in names) {
                                // the table the setting is read from, as the provider serves a moved
                                // setting from its new table under either name of the table
                                val idDatabase = syntheticSettingIdTable(database, singleName, ::getOverriddenDatabaseName)
                                syntheticSettingIdCell(dataHolder.getOrPutSyntheticSettingId(caller, idDatabase, singleName) {
                                    syntheticSettingId(service.getSpoofedSettingNames(caller, idDatabase), singleName)
                                })
                            } else null

                            rows.add(names.map { key ->
                                when (key) {
                                    KEY_NAME -> singleName
                                    KEY_VALUE -> spoofed
                                    KEY_ID -> id
                                    else -> syntheticSettingCell(key)
                                }
                            }.toMutableList())

                            filteredEntryCount++
                        }
                    }

                    if (singleName == null && !hasSelection) {
                        val idIndex = names.indexOf(KEY_ID)
                        val spoofedNames = service.getSpoofedSettingNames(caller, database)

                        for (name in spoofedNames) {
                            if (name in seenNames) continue
                            val value = service.getSpoofedSetting(caller, name, database)?.value ?: continue
                            val id = if (idIndex >= 0)
                                syntheticSettingIdCell(dataHolder.getOrPutSyntheticSettingId(caller, database, name) {
                                    syntheticSettingId(spoofedNames, name)
                                })
                            else null
                            rows.add(names.map { key ->
                                when (key) {
                                    KEY_NAME -> name
                                    KEY_VALUE -> value
                                    KEY_ID -> id
                                    else -> syntheticSettingCell(key)
                                }
                            }.toMutableList())

                            filteredEntryCount++
                        }
                    }

                    if (filteredEntryCount > 0) {
                        logD(TAG) { "@spoofSettings QUERY-a $filteredEntryCount entries in $database replaced for $caller" }
                        service.increaseSettingsFilterCount(caller, filteredEntryCount)
                    }

                    hookData.result = buildCursor(names, rows)
                },
            )

            hookAfter(
                CONTENT_PROVIDER_TRANSPORT_CLASS,
                "call",
            ) { _, frame, hookData ->
                val args = frame.dumpArgs()
                val callingApps = getCallingPackages(args)
                val caller = callingApps.firstOrNull { service.isAnySettingsReplacementsEnabled(it) }
                if (caller == null) return@hookAfter

                val methodIdx = args.indexOfFirst {
                    it is String && it.startsWithMultiple("GET_", "LIST_")
                }
                if (methodIdx < 1) return@hookAfter
                val method = args[methodIdx] as String

                val authority = args[methodIdx - 1]
                if (authority != AUTHORITY_NAME) return@hookAfter

                val name = args[methodIdx + 1] as? String

                logD(TAG) { "@spoofSettings CALL received caller: ${callingApps.contentToString()}, method: $method, name: $name" }

                when (method) {
                    "GET_global", "GET_secure", "GET_system" -> {
                        val database = method.substring(method.indexOf('_') + 1)
                        val overriddenDatabase = getOverriddenDatabaseName(database, name!!)
                        val replacement = service.getSpoofedSetting(caller, name, overriddenDatabase)
                        if (replacement != null) {
                            logD(TAG) { "@spoofSettings CALL $name in $database replaced for $caller" }

                            val returnVal = hookData.result as? Bundle
                            (if (returnVal != null) Bundle(returnVal) else Bundle()).apply {
                                putString(Settings.NameValueTable.VALUE, replacement.value)
                                hookData.result = this
                            }

                            service.increaseSettingsFilterCount(caller)
                        }
                    }
                    "LIST_global", "LIST_secure", "LIST_system" -> {
                        val returnVal = hookData.result as? Bundle ?: return@hookAfter
                        val lines = returnVal.getStringArrayList("result_settings_list") ?: return@hookAfter

                        val out = ArrayList<String>(lines.size)
                        val database = method.substring(method.indexOf('_') + 1)
                        var filteredEntryCount = 0
                        for (line in lines) {
                            val sep = line.indexOf('=')
                            if (sep <= 0) {
                                out.add(line)
                                continue
                            }

                            val key = line.substring(0, sep)
                            val dbName = getOverriddenDatabaseName(database, key)

                            val repl = service.getSpoofedSetting(caller, key, dbName)
                            if (repl == null) {
                                out.add(line)
                            } else {
                                filteredEntryCount++
                                if (repl.value != null) out.add("$key=${repl.value}")
                            }
                        }

                        val present = out.mapNotNull { line ->
                            line.substringBefore('=').takeIf { '=' in line }
                        }.toHashSet()

                        for (name in service.getSpoofedSettingNames(caller, database)) {
                            if (name in present) continue
                            val repl = service.getSpoofedSetting(caller, name, database) ?: continue
                            if (repl.value != null) {
                                out.add("$name=${repl.value}")
                                filteredEntryCount++
                            }
                        }

                        if (filteredEntryCount > 0) {
                            service.increaseSettingsFilterCount(caller, filteredEntryCount)
                            returnVal.putStringArrayList("result_settings_list", out)
                            hookData.result = returnVal
                        }
                    }
                }
            }
        }
    }

    private fun buildCursor(names: List<String>, rows: List<List<Any?>>) =
        MatrixCursor(names.toTypedArray(), rows.size).apply {
            rows.forEach { addRow(it) }
        }

    private fun resolveSetting(caller: String, database: String, name: String): Pair<Boolean, String?> {
        val dbName = getOverriddenDatabaseName(database, name)
        val repl = service.getSpoofedSetting(caller, name, dbName)
        return (repl != null) to repl?.value
    }

    @SuppressLint("Range")
    private fun resolveColumnValue(cursor: Cursor, col: String): Any? {
        val idx = cursor.getColumnIndex(col)
        if (idx < 0 || cursor.isNull(idx)) return null

        return when (cursor.getType(idx)) {
            Cursor.FIELD_TYPE_INTEGER -> cursor.getLong(idx)
            Cursor.FIELD_TYPE_STRING  -> cursor.getString(idx)
            Cursor.FIELD_TYPE_FLOAT   -> cursor.getDouble(idx)
            Cursor.FIELD_TYPE_BLOB    -> cursor.getBlob(idx)
            else -> null
        }
    }

    private fun getCallingPackages(args: Array<Any?>): Array<String> {
        val callingUid = Binder.getCallingUid()

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val attrSource = args.firstOrNullWithType<AttributionSource>()
            if (attrSource?.uid == callingUid && attrSource.packageName != null) {
                return arrayOf(attrSource.packageName!!)
            }
        }

        return ServiceUtils.getPackagesForUidLocal(pms, callingUid)
    }
}

/** The where clauses SettingsProvider takes for a single setting (SettingsProvider.Arguments). */
private val WHERE_NAME_ARG = Regex("""[\s]*name[\s]*=[\s]*\?[\s]*""")
private val WHERE_NAME_ARG_IN_BRACKETS = Regex("""[\s]*\([\s]*name[\s]*=[\s]*\?[\s]*\)[\s]*""")
private val WHERE_NAME_LITERAL = Regex("""[\s]*name[\s]*=[\s]*['"].*['"][\s]*""")
private val WHERE_NAME_LITERAL_IN_BRACKETS = Regex("""[\s]*\([\s]*name[\s]*=[\s]*['"].*['"][\s]*\)[\s]*""")

/**
 * The setting name SettingsProvider reads from a where clause and its arguments: for name=? with
 * exactly one argument, the argument; for name='...' or name="...", the text between the first and
 * the last quote character, whatever lies between them. Any other clause names no setting (the
 * provider rejects it).
 */
internal fun findNameMatchFromArgs(selection: String, args: Array<String>): String? {
    if ((WHERE_NAME_ARG.matches(selection) || WHERE_NAME_ARG_IN_BRACKETS.matches(selection)) &&
        args.size == 1
    ) {
        return args[0]
    }

    if (WHERE_NAME_LITERAL.matches(selection) || WHERE_NAME_LITERAL_IN_BRACKETS.matches(selection)) {
        val start = maxOf(selection.indexOf('\''), selection.indexOf('"')) + 1
        val end = maxOf(selection.lastIndexOf('\''), selection.lastIndexOf('"'))
        return if (start <= end) selection.substring(start, end) else null
    }

    return null
}

/**
 * Whether the selection argument of a settings query (a Bundle of query args, or the where clause)
 * narrows the rows. SettingsProvider is given only the where clause and its arguments out of the
 * Bundle (ContentProvider.query) and lists the whole table when both are null, whatever else the
 * Bundle holds, such as a limit or an offset.
 */
internal fun selectsSettingsRows(selection: Any?): Boolean = when (selection) {
    is Bundle -> selection.getString(ContentResolver.QUERY_ARG_SQL_SELECTION) != null ||
            selection.getStringArray(ContentResolver.QUERY_ARG_SQL_SELECTION_ARGS) != null
    else -> !(selection as? String).isNullOrEmpty()
}

/**
 * The projection SettingsProvider is asked for: the caller's columns, then name and value where
 * missing, which the rows are told apart by. The provider returns a row per setting for every
 * projection it accepts, an empty one or one without name and value included, so each of these
 * rows is checked and rebuilt in the caller's columns.
 */
internal fun settingsProviderProjection(projection: Array<String>): Array<String> =
    (projection.toList() + listOf("name", "value").filter { it !in projection }).toTypedArray()

/** The lowest _id of a settings row the hook makes up for a setting that does not exist. */
internal const val SYNTHETIC_SETTING_ID_BASE = 2_000_000L

/**
 * The _id of the made-up row for [name], by its place among the caller's spoofed names. It is not
 * taken above the ids of the returned rows: SettingsProvider gives every write the next id of the
 * table, so a real setting would soon get that id too.
 */
internal fun syntheticSettingId(spoofedNames: Collection<String>, name: String): Long =
    SYNTHETIC_SETTING_ID_BASE + 1 + spoofedNames.indexOf(name).coerceAtLeast(0)

/**
 * The table a made-up row's _id is kept and counted in: the table the provider reads the setting
 * from ([overriddenDatabase], the moved-settings lookup), so a moved setting gets one id through
 * either name of its table.
 */
internal fun syntheticSettingIdTable(
    database: String,
    name: String,
    overriddenDatabase: (String, String) -> String,
): String = overriddenDatabase(database, name)

/** The _id cell of a made-up row: SettingsProvider puts the id into its rows as text. */
internal fun syntheticSettingIdCell(id: Long): Any = id.toString()

/**
 * A made-up row's cell in a column other than _id, name and value: where SettingsProvider returns
 * is_preserved_in_restore, it writes it as text ("true" or "false"); a setting that was never
 * restored is not preserved.
 */
internal fun syntheticSettingCell(column: String): Any? =
    if (column == "is_preserved_in_restore") "false" else null

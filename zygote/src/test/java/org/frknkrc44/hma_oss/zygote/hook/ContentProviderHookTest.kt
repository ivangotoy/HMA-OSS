package org.frknkrc44.hma_oss.zygote.hook

import android.content.ContentResolver
import android.os.Bundle
import org.junit.Assert.assertEquals
import org.junit.Test

class ContentProviderHookTest {
    private val spoofedNames = linkedSetOf("made_up_first", "made_up_second", "made_up_third")

    /**
     * A table's real ids keep growing (each write takes the next one), so the made-up ids must not
     * follow the highest returned id: they stay apart from every id a real setting reaches.
     */
    @Test
    fun syntheticIdsStayAboveRealIds() {
        val ids = spoofedNames.map { syntheticSettingId(spoofedNames, it) }

        assertEquals(listOf(2_000_001L, 2_000_002L, 2_000_003L), ids)
    }

    @Test
    fun syntheticIdCellIsTextLikeTheProviderRows() {
        val cell = syntheticSettingIdCell(2_000_001L)

        assertEquals(String::class, cell::class)
        assertEquals("2000001", cell)
    }

    @Test
    fun syntheticRowIsNotPreservedInRestoreLikeTheProviderRows() {
        assertEquals("false", syntheticSettingCell("is_preserved_in_restore"))
    }

    private fun nameOf(where: String, vararg args: String) = findNameMatchFromArgs(where, arrayOf(*args))

    @Test
    fun namesTheSettingTheProviderReads() {
        assertEquals(
            listOf("made_up_a", "made_up_a", "made_up_a", "made_up_a"),
            listOf(
                nameOf("name=?", "made_up_a"),
                nameOf(" ( name = ? ) ", "made_up_a"),
                nameOf("name='made_up_a'"),
                nameOf(" (name = \"made_up_a\") "),
            ),
        )
    }

    /** The provider looks up the text from the first to the last quote, which names no spoofed setting. */
    @Test
    fun literalNameRunsFromTheFirstToTheLastQuote() {
        assertEquals(
            listOf("made_up_a' or name='made_up_b", "made_up_a''b", "made_up_b"),
            listOf(
                nameOf("name='made_up_a' or name='made_up_b'"),
                nameOf("name='made_up_a''b'"),
                nameOf("name='made_up_a\"made_up_b'"),
            ),
        )
    }

    /** A quoted clause is taken as a literal name even when it holds a placeholder. */
    @Test
    fun placeholderInsideALiteralClauseIsNotAnArgument() {
        assertEquals("made_up_a' or name=?", nameOf("name='made_up_a' or name=?'", "made_up_b"))
    }

    private fun queryArgs(fill: Bundle.() -> Unit) = Bundle().apply(fill)

    /** The provider lists the whole table for these, so the spoofed settings belong in the listing. */
    @Test
    fun queryArgsWithoutAWhereClauseListTheTable() {
        assertEquals(
            listOf(false, false, false, false),
            listOf(
                selectsSettingsRows(null),
                selectsSettingsRows(queryArgs {}),
                selectsSettingsRows(queryArgs {
                    putInt(ContentResolver.QUERY_ARG_LIMIT, 5)
                    putInt(ContentResolver.QUERY_ARG_OFFSET, 1)
                }),
                selectsSettingsRows(queryArgs { putString(ContentResolver.QUERY_ARG_SQL_SELECTION, null) }),
            ),
        )
    }

    @Test
    fun queryArgsWithAWhereClauseSelectRows() {
        assertEquals(
            listOf(true, true, true),
            listOf(
                selectsSettingsRows(queryArgs { putString(ContentResolver.QUERY_ARG_SQL_SELECTION, "name=?") }),
                selectsSettingsRows(queryArgs {
                    putStringArray(ContentResolver.QUERY_ARG_SQL_SELECTION_ARGS, arrayOf("made_up_a"))
                }),
                selectsSettingsRows("name='made_up_a'"),
            ),
        )
    }

    private fun asked(vararg projection: String) = settingsProviderProjection(arrayOf(*projection)).toList()

    /** The provider answers these with a row per setting too, so the rows must be told apart by name. */
    @Test
    fun projectionsWithoutNameAndValueAskForThem() {
        assertEquals(
            listOf(
                listOf("name", "value"),
                listOf("is_preserved_in_restore", "name", "value"),
                listOf("_id", "name", "value"),
            ),
            listOf(asked(), asked("is_preserved_in_restore"), asked("_id")),
        )
    }

    @Test
    fun projectionWithNameAndValueIsAskedAsIs() {
        assertEquals(listOf("value", "_id", "name"), asked("value", "_id", "name"))
    }

    /** Clauses the provider rejects name no setting. */
    @Test
    fun otherClausesNameNoSetting() {
        assertEquals(
            listOf<String?>(null, null, null),
            listOf(
                nameOf("name=? and value=?", "made_up_a", "made_up_b"),
                nameOf("NAME='made_up_a'"),
                nameOf("value='made_up_a'"),
            ),
        )
    }

    /** A setting moved from secure to global is read from global through either table name. */
    @Test
    fun movedSettingGetsOneIdThroughEitherTable() {
        val moved = "made_up_moved"
        val overridden = { database: String, name: String -> if (name == moved) "global" else database }
        val namesOf = mapOf(
            "secure" to linkedSetOf("made_up_first", "made_up_second"),
            "global" to linkedSetOf(moved),
        )
        val idThrough = { database: String ->
            val table = syntheticSettingIdTable(database, moved, overridden)
            table to syntheticSettingId(namesOf.getValue(table), moved)
        }

        assertEquals("global" to 2_000_001L, idThrough("secure"))
        assertEquals(idThrough("global"), idThrough("secure"))
        assertEquals("secure", syntheticSettingIdTable("secure", "made_up_first", overridden))
    }
}

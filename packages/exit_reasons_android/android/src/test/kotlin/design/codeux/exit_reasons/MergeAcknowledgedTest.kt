package design.codeux.exit_reasons

import org.junit.Assert.assertEquals
import org.junit.Test

class MergeAcknowledgedTest {
    private val held = setOf("300/3", "200/2", "100/1")

    @Test
    fun addsTheKeysToWhatWasStored() {
        assertEquals(
            setOf("100/1", "200/2"),
            mergeAcknowledged(setOf("100/1"), listOf("200/2"), held),
        )
    }

    @Test
    fun acknowledgementsInAnyOrderAddUp() {
        val first = mergeAcknowledged(emptySet(), listOf("300/3"), held)
        val second = mergeAcknowledged(first, listOf("100/1"), held)
        assertEquals(setOf("300/3", "100/1"), second)
    }

    @Test
    fun dropsKeysAndroidNoLongerHolds() {
        assertEquals(
            setOf("100/1", "200/2"),
            mergeAcknowledged(setOf("50/9", "100/1"), listOf("200/2", "999/9"), held),
        )
    }

    @Test
    fun anEmptyHistoryPrunesNothing() {
        assertEquals(
            setOf("100/1", "200/2"),
            mergeAcknowledged(setOf("100/1"), listOf("200/2"), emptySet()),
        )
    }

    @Test
    fun aReusedPidIsANewExit() {
        // The old exit of pid 2 aged out and a new one took its pid.
        val next = mergeAcknowledged(setOf("200/2"), emptyList(), setOf("700/2"))
        assertEquals(emptySet<String>(), next)
    }
}

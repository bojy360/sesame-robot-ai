package com.example.flutter_sesame.vision

import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class SweepMapTest {
    private val origin = doubleArrayOf(0.0, 0.0, 0.13)
    private fun point(distance: Float) = floatArrayOf(0f, distance, 0.13f, 100f, 150f, 200f)

    @Test fun repeatedSweepsReplaceDepthInsteadOfAddingGhostLayers() {
        val map = SweepMap()
        val near = point(0.5f)
        map.add(near, origin, 0.8)
        val corrected = point(0.7f)
        map.add(corrected, origin, 0.95)
        repeat(100) { map.add(point(1.0f), origin, 0.7) }
        assertSame(corrected, map.points().single())
    }

    @Test fun centralObservationWinsRegardlessOfFrameOrder() {
        val best = point(0.6f)
        for (reverse in listOf(false, true)) {
            val map = SweepMap()
            val frames = listOf(point(0.8f) to 0.8, best to 0.99)
            for ((point, quality) in if (reverse) frames.reversed() else frames) {
                map.add(point, origin, quality)
            }
            assertSame(best, map.points().single())
        }
    }

    @Test fun usesCameraOriginAndKeepsDistinctDirections() {
        val map = SweepMap()
        map.add(floatArrayOf(0f, 0.5f, 0.63f), origin, 0.8)
        map.add(floatArrayOf(0f, 1.0f, 1.13f), origin, 0.95)
        // Both points above are on the same ray from the camera, not from
        // the table origin. A second direction must still remain distinct.
        map.add(floatArrayOf(1f, 0f, 0.13f), origin, 0.9)
        assertEquals(2, map.points().count())
        map.clear()
        assertTrue(map.points().none())
    }
}

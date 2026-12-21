package online.ymessage.core

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class VersionsTest {
    @Test fun onlyAHigherNumericVersionIsAnUpdate() {
        assertTrue(isNewerVersion("1.10.0", "1.9.9"))
        assertFalse(isNewerVersion("1.3.9", "1.3.9"))
        assertFalse(isNewerVersion("1.3", "1.3.0"))
        assertFalse(isNewerVersion("<html>", "1.3.9"))
    }
}

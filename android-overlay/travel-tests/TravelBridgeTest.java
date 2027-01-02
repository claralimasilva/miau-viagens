package br.com.miau.viagens;

import org.junit.Test;
import static org.junit.Assert.*;

public class TravelBridgeTest {
    @Test public void zonesAndCivilTimesAreStrict(){
        assertNull(TravelBridge.zone("not/a/timezone"));
        assertNull(TravelBridge.zone("UTC+14:30"));
        assertNotNull(TravelBridge.zone("America/Fortaleza"));
        assertEquals(Long.valueOf(1798804800000L),TravelBridge.resolve("2027-01-01",540,"UTC-03:00"));
        assertNull(TravelBridge.resolve("2027-02-30",540,"UTC"));
        assertNull(TravelBridge.resolve("2027-03-14",150,"America/New_York"));
        assertNull(TravelBridge.resolve("2027-11-07",90,"America/New_York"));
        assertNotNull(TravelBridge.resolve("2027-11-07",180,"America/New_York"));
    }

    @Test public void keysAreTripScopedAndDeduplicated(){
        assertTrue(TravelReminder.validKey("manual:1:documents:1798804800000",1,"documents",1798804800000L));
        assertFalse(TravelReminder.validKey("manual:1:documents:1798804800000",2,"documents",1798804800000L));
        assertFalse(TravelReminder.validKey("manual:1:secret:1798804800000",1,"secret",1798804800000L));
    }
}

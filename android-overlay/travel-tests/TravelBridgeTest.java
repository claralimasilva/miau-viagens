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

    @Test public void precisionOnlyWithExplicitOptInAndSystemAccess(){
        assertFalse(TravelReminder.exactMode(false,false));
        assertFalse(TravelReminder.exactMode(false,true));
        assertFalse(TravelReminder.exactMode(true,false));
        assertTrue(TravelReminder.exactMode(true,true));
        assertTrue(TravelReminder.recoveryAction("android.intent.action.BOOT_COMPLETED"));
        assertTrue(TravelReminder.recoveryAction("android.intent.action.MY_PACKAGE_REPLACED"));
        assertTrue(TravelReminder.recoveryAction("android.intent.action.TIME_SET"));
        assertTrue(TravelReminder.recoveryAction("android.intent.action.TIMEZONE_CHANGED"));
        assertTrue(TravelReminder.recoveryAction("android.app.action.SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED"));
        assertFalse(TravelReminder.recoveryAction("br.com.miau.viagens.TRAVEL_REMINDER"));
        assertFalse(TravelReminder.recoveryAction(null));
    }

    @Test public void lateRecoveryPreservesResolvedUtcInstantWithinWindow(){
        long now=1798804800000L;
        assertEquals(now+60_000,TravelReminder.restoredAt(now,now+60_000));
        assertEquals(now+1_000,TravelReminder.restoredAt(now,now-1_000));
        assertFalse(TravelReminder.expired(now,now-TravelReminder.MAX_DELAY));
        assertTrue(TravelReminder.expired(now,now-TravelReminder.MAX_DELAY-1));
        assertTrue(TravelReminder.expired(now,0));
        assertFalse(TravelReminder.expired(now,now+60_000));
    }

    @Test public void linkedAuthorityMustMatchExactGenerationAndScope(){
        long at=1798804800000L;
        String key="linked:7:itinerary:"+("a".repeat(32));
        assertTrue(TravelReminder.validKey(key,7,"itinerary",at));
        assertTrue(TravelReminder.validKey(key,7,"itinerary",at+1000));
        assertFalse(TravelReminder.validKey(key,8,"itinerary",at));
        assertFalse(TravelReminder.validKey("linked:7:packing:"+("a".repeat(32)),7,"packing",at));
        assertFalse(TravelReminder.validKey("linked:7:itinerary:"+("A".repeat(32)),7,"itinerary",at));
        var current=new TravelReminder.Desired(key,7,"itinerary",at);
        assertTrue(TravelReminder.matchesDesired(current,key,7,"itinerary",at));
        assertFalse(TravelReminder.matchesDesired(current,key,7,"itinerary",at+1000));
        assertFalse(TravelReminder.matchesDesired(current,key,8,"itinerary",at));
        assertFalse(TravelReminder.matchesDesired(current,key,7,"documents",at));
        assertFalse(TravelReminder.matchesDesired(null,key,7,"itinerary",at));
        assertFalse(TravelReminder.matchesDesired(new TravelReminder.Desired(key,7,"itinerary",null),
            key,7,"itinerary",at));
    }

    @Test public void keysAreTripScopedAndDeduplicated(){
        assertTrue(TravelReminder.validKey("manual:1:documents:1798804800000",1,"documents",1798804800000L));
        assertFalse(TravelReminder.validKey("manual:1:documents:1798804800000",2,"documents",1798804800000L));
        assertFalse(TravelReminder.validKey("manual:1:secret:1798804800000",1,"secret",1798804800000L));
    }
}

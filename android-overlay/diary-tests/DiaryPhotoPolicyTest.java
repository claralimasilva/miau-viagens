package br.com.miau.viagens;

import org.junit.Test;
import static org.junit.Assert.*;

public final class DiaryPhotoPolicyTest {
    @Test public void keepsUsualPhoneResolution(){
        assertEquals(1,DiaryPhotoPolicy.sample(4000,3000));
        assertEquals(2,DiaryPhotoPolicy.sample(8000,6000));
        assertEquals(2,DiaryPhotoPolicy.sample(4000,4000));
        assertEquals(1,DiaryPhotoPolicy.sample(640,480));
        assertEquals(0.75,DiaryPhotoPolicy.fitScale(4000,3000,3000),0);
        assertEquals(1.0,DiaryPhotoPolicy.fitScale(640,480,3000),0);
        assertEquals(1.0,DiaryPhotoPolicy.fitScale(120,64,256),0);
    }
    @Test public void rejectsExcessiveSourceAndDecode(){
        for(int[] dimensions:new int[][]{{0,1},{1,-1},{10000,10000},{Integer.MAX_VALUE,1000}}){
            try{DiaryPhotoPolicy.sample(dimensions[0],dimensions[1]);fail();}
            catch(IllegalArgumentException expected){}
        }
        assertFalse(DiaryPhotoPolicy.validDecoded(5000,100));
        assertFalse(DiaryPhotoPolicy.validDecoded(4096,4096));
        assertTrue(DiaryPhotoPolicy.validDecoded(4000,3000));
        assertTrue(DiaryPhotoPolicy.validDecoded(3000,3000));
        assertTrue(DiaryPhotoPolicy.INPUT_LIMIT>DiaryPhotoPolicy.OUTPUT_LIMIT);
        assertEquals(6*1024*1024,DiaryPhotoPolicy.OUTPUT_LIMIT);
    }
}

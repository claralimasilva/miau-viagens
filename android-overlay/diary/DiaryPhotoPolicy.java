package br.com.miau.viagens;

/** Bounds for the deliberate diary-photo import, independent of cover limits. */
final class DiaryPhotoPolicy {
    static final int INPUT_LIMIT=40*1024*1024;
    static final int OUTPUT_LIMIT=6*1024*1024;
    static final int THUMB_LIMIT=256*1024;
    static final int MAX_EDGE=3000;
    static final int THUMB_EDGE=256;
    static final long SOURCE_PIXELS=64_000_000L;
    static final long DECODE_PIXELS=12_000_000L;
    static final int DECODE_EDGE=4096;

    private DiaryPhotoPolicy(){}

    static int sample(int width,int height){
        if(width<1||height<1||(long)width*height>SOURCE_PIXELS)
            throw new IllegalArgumentException("Dimensões da foto");
        int sample=1;
        while(Math.max(ceil(width,sample),ceil(height,sample))>DECODE_EDGE||
            (long)ceil(width,sample)*ceil(height,sample)>DECODE_PIXELS)
            sample*=2;
        return sample;
    }

    static boolean validDecoded(int width,int height){
        return width>0&&height>0&&Math.max(width,height)<=DECODE_EDGE&&
            (long)width*height<=DECODE_PIXELS;
    }

    static double fitScale(int width,int height,int edge){
        if(width<1||height<1||edge<1)throw new IllegalArgumentException();
        return Math.min(1.0,(double)edge/Math.max(width,height));
    }

    private static int ceil(int value,int divisor){return (int)(((long)value+divisor-1)/divisor);}
}

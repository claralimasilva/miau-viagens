package br.com.miau.viagens;

public final class OfflineMapBudgetTest {
    @org.junit.Test public void validatesRegionAndDurableBudget(){main(new String[0]);}
    private static int checks;
    private static void check(boolean ok){checks++;if(!ok)throw new AssertionError("Check "+checks);}
    private static void reject(Runnable action){try{action.run();}catch(RuntimeException expected){checks++;return;}throw new AssertionError("Expected rejection");}
    public static void main(String[] args){
        check(OfflineMapBudget.tiles(1,1,-1,-1,0,0)==2);
        check(OfflineMapBudget.tiles(1,1,-1,-1,1,1)==8);
        check(OfflineMapBudget.tiles(1,1,-1,-1,0,1)==10);
        check(OfflineMapBudget.tiles(-3.71,-38.52,-3.74,-38.55,12,15)>0);
        check(OfflineMapBudget.tiles(80,170,-80,0,9,16)>OfflineMapBudget.MAX_ESTIMATED_TILES);
        reject(()->OfflineMapBudget.tiles(86,10,1,0,1,5));
        reject(()->OfflineMapBudget.tiles(10,181,1,170,1,5));
        reject(()->OfflineMapBudget.tiles(10,-170,1,170,1,5));
        reject(()->OfflineMapBudget.tiles(10,170,1,-170,1,5));
        reject(()->OfflineMapBudget.tiles(10,10,1,0,5,17));
        reject(()->OfflineMapBudget.tiles(10,10,1,0,5,4));
        reject(()->OfflineMapBudget.tiles(Double.NaN,10,1,0,5,6));
        var start=new OfflineMapBudget.Usage(0,0);
        var two=start.reserve().reserve();
        check(two.requests()==2&&two.bytes()==2*OfflineMapBudget.RESERVATION);
        var partial=two.settle(10000);
        check(partial.requests()==2&&partial.bytes()>OfflineMapBudget.RESERVATION+10000);
        // Outstanding reservation remains charged across restart.
        var restart=new OfflineMapBudget.Usage(partial.requests(),partial.bytes());
        check(restart.equals(partial));
        var settled=restart.settle(20000);
        check(settled.requests()==2&&settled.bytes()==30000+2*(OfflineMapBudget.RESERVATION-OfflineMapBudget.BODY_BYTES));
        reject(()->two.settle(OfflineMapBudget.BODY_BYTES+1));
        reject(()->new OfflineMapBudget.Usage(3000,0).reserve());
        reject(()->new OfflineMapBudget.Usage(1,OfflineMapBudget.MAX_BYTES-OfflineMapBudget.RESERVATION+1).reserve());
        reject(()->new OfflineMapBudget.Usage(-1,0));
        reject(()->new OfflineMapBudget.Usage(0,-1));
        var bounded=new OfflineMapBudget.Usage(0,0);
        for(int i=0;i<50;i++){
            try{bounded=bounded.reserve();}catch(IllegalStateException stop){break;}
        }
        check(bounded.bytes()<=OfflineMapBudget.MAX_BYTES);
        final var finalBounded=bounded;
        reject(finalBounded::reserve);
        System.out.println("Offline map budget: "+checks+" checks passed");
    }
}

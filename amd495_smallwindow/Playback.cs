using System;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;
namespace Port495 {
public sealed class Playback:IDisposable {
 public const int Chunk=400000, PerBatch=100, PerCpi=12000, RingBatches=24;
 public readonly byte[][] Template=new byte[120][];
 readonly byte[][] ring=new byte[RingBatches][];
 readonly long[] version=new long[2400];
 public readonly long[] Published,End;
 public long Origin; public int Produced,Consumed,Lost;
 public Exception Failure; Thread thread; bool cancel;
 [DllImport("winmm.dll")] static extern uint timeBeginPeriod(uint ms);
 [DllImport("winmm.dll")] static extern uint timeEndPeriod(uint ms);
 public Playback(string path,int cpis){Published=new long[PerCpi*cpis];End=new long[cpis];
 using(var f=File.OpenRead(path)){if(f.Length!=4800000000L)throw new IOException("ADC byte count");for(int b=0;b<120;b++){var a=Template[b]=new byte[Chunk*PerBatch];int read=0;while(read<a.Length){int n=f.Read(a,read,a.Length-read);if(n==0)throw new EndOfStreamException();read+=n;}}}
 for(int i=0;i<ring.Length;i++)ring[i]=new byte[Chunk*PerBatch];}
 public void Start(){
 timeBeginPeriod(1);thread=new Thread(Produce);thread.IsBackground=true;thread.Name="Independent 1 ms ADC";thread.Start();}
 void Produce(){try{Origin=Stopwatch.GetTimestamp();double hz=Stopwatch.Frequency;
 for(int i=0;i<Published.Length&&!Volatile.Read(ref cancel);i++){
 long due=Origin+(long)Math.Round((i+1)*hz/1000);
 while(true){long rem=due-Stopwatch.GetTimestamp();if(rem<=0)break;if(rem>hz*.002)Thread.Sleep(1);else Thread.SpinWait(28);}
 int batch=i/100,offset=(i%100)*Chunk,slot=i%2400;
 if(i-Volatile.Read(ref Consumed)>=2400)Interlocked.Increment(ref Lost);
 Volatile.Write(ref version[slot],-(i+1));
 Buffer.BlockCopy(Template[batch%120],offset,ring[batch%24],offset,Chunk);
 Volatile.Write(ref version[slot],i+1);
 long time=Stopwatch.GetTimestamp();Published[i]=time;if((i+1)%PerCpi==0)End[i/PerCpi]=time;
 Volatile.Write(ref Produced,i+1);
 }}catch(Exception ex){Failure=ex;} }
 public bool Ready(int batch){return Volatile.Read(ref Produced)>=(batch+1)*100;}
 public void Read(int batch,byte[] dst){int chunk=batch*100;if(Volatile.Read(ref Consumed)!=chunk)throw new Exception("reader sequence");
 if(!Ready(batch))throw new Exception("unpublished batch");
 for(int i=chunk;i<chunk+100;i++)if(Volatile.Read(ref version[i%2400])!=i+1)throw new IOException("overwritten input");
 Buffer.BlockCopy(ring[batch%24],0,dst,0,dst.Length);
 for(int i=chunk;i<chunk+100;i++)if(Volatile.Read(ref version[i%2400])!=i+1)throw new IOException("overwrite during copy");
 Volatile.Write(ref Consumed,chunk+100);}
 public void Drain(){if(thread!=null)thread.Join();}
 public void Dispose(){Volatile.Write(ref cancel,true);if(thread!=null){thread.Join();timeEndPeriod(1);thread=null;}}
}
}

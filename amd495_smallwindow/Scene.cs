using System;
using System.IO;
namespace Port495 {
public sealed class Scene {
 public double[] Constants,X,Y,Descriptor;
 public float[] Ramp;
 public int[] Starts,Centers;
 static double[] Doubles(BinaryReader r,int n){var a=new double[n];for(int i=0;i<n;i++)a[i]=r.ReadDouble();return a;}
 public Scene(string file){using(var r=new BinaryReader(File.OpenRead(file))){
 if(r.ReadInt32()!=4950601)throw new IOException("scene format");
 Constants=Doubles(r,7);X=Doubles(r,601);Y=Doubles(r,601);Centers=new int[10];for(int i=0;i<10;i++)Centers[i]=r.ReadInt32();
 Ramp=new float[81920];for(int i=0;i<Ramp.Length;i++)Ramp[i]=r.ReadSingle();
 Starts=new int[12000];for(int i=0;i<12000;i++)Starts[i]=r.ReadInt32();
 Descriptor=Doubles(r,20*12000);if(r.BaseStream.Position!=r.BaseStream.Length)throw new IOException("scene length");}}
 public void FrontParams(int b,int[] starts,double[] speeds){for(int t=0;t<10;t++)for(int i=0;i<10;i++){int ix=1200*t+10*b+i;starts[t*10+i]=Starts[ix];speeds[t*10+i]=Descriptor[20*ix+15];}}
 // Only current and previously published 100 ms epochs from this CPI enter the fit.
 void Derivatives(int t,int b,out double a,out double j){
 a=0;j=0;if(b==0)return;int n=Math.Min(10,b+1),start=b+1-n,degree=Math.Min(2,n-1),d=degree+1;
 int off=20*(1200*t+10*start);double first=Descriptor[off],last=Descriptor[off+200*(n-1)],center=0,span=last-first;
 for(int i=0;i<n;i++)center+=Descriptor[off+i*200];center/=n;
 double[,] g=new double[d,d+1];double baseV=Descriptor[off+3];
 for(int i=0;i<n;i++){double u=(Descriptor[off+200*i]-center)/span,v=Descriptor[off+200*i+3]-baseV;
 double[] x={1,u,u*u};for(int row=0;row<d;row++){for(int col=0;col<d;col++)g[row,col]+=x[row]*x[col];g[row,d]+=x[row]*v;}}
 for(int p=0;p<d;p++){double h=g[p,p];if(!(Math.Abs(h)>1e-12))throw new ArithmeticException("prior rank");for(int c=p;c<=d;c++)g[p,c]/=h;for(int row=0;row<d;row++)if(row!=p){double v=g[row,p];for(int c=p;c<=d;c++)g[row,c]-=v*g[p,c];}}
 a=g[1,d]/span;if(d==3){a+=2*g[2,d]*(Descriptor[off+(n-1)*200+1]-center)/(span*span);j=2*g[2,d]/(span*span);}
 }
 public double[] Model(int b){var result=new double[2000];double c=Constants[1];
 for(int t=0;t<10;t++){double a,j;Derivatives(t,b,out a,out j);
 for(int pulse=0;pulse<10;pulse++){int src=20*(t*1200+b*10+pulse),o=20*(t*10+pulse);Array.Copy(Descriptor,src,result,o,20);
 double tr=result[o+5],r0=result[o+2],v0=result[o+3],epoch=result[o+1];
 double ts=tr-(r0+v0*(tr-epoch))/(c+v0),u=ts-epoch,r=r0+v0*u+0.5*a*u*u+j*u*u*u/6,v=v0+a*u+0.5*j*u*u;
 ts-=(ts+r/c-tr)/(1+v/c);u=ts-epoch;r=r0+v0*u+0.5*a*u*u+j*u*u*u/6;v=v0+a*u+0.5*j*u*u;
 double angle=result[o+6]*(ts-result[o+7]);result[o+8]=ts;result[o+9]=r;result[o+10]=Math.Cos(angle);result[o+11]=Math.Sin(angle);
 result[o+16]=a;result[o+17]=j;result[o+18]=v;result[o+19]=a+j*u;}}
 return result;}
}
}

typedef struct {
    double c, fL, k, Tp, bias, df, f0, norm;
} Constants;

inline float2 point_bp(double x,double y,__global const double *p,__global const float2 *data,int dataOffset,Constants C){
 const double tr=p[5],tsRef=p[8],Rc=p[9];
 double dy=y*p[10]+x*p[11],dv=p[6]*(-y*p[11]+x*p[10]);
const double numerator=2*Rc*dy+x*x+y*y;
        const double Rref=sqrt(Rc*Rc+numerator);
        const double dR=numerator/(Rref+Rc);
        const double vc=p[18],ac=p[19];
        const double vref=(vc*(Rc+dy)+Rc*dv)/Rref;
        double epsilon=-dR/(C.c+vref);
        const double acceleration=(vc*vc+(Rc+dy)*ac+2*vc*dv-
                Rc*p[6]*p[6]*dy-vref*vref)/Rref;
            double R=Rref+vref*epsilon+.5*acceleration*epsilon*epsilon;
            double v=vref+acceleration*epsilon;
            double ts=tsRef+epsilon;
        const double te=ts-R/C.c, ul=tr-p[4], ue=te-p[0];
    const double beta=(C.c-p[15])/(C.c+p[15]),q=C.Tp/2;
    const double comp=C.fL*(1-beta)*q+.5*C.k*(1-beta*beta)*q*q;
    const double compF=C.fL*(1-beta)+C.k*(1-beta*beta)*q;
    // Every FDM lane has its own physical LO shift, IF crop and range axis.
    const double frequency=C.fL+C.k*ul-(C.fL+C.k*ue)*
        (C.c-v)/(C.c+v)-compF+p[12]-p[13];
    const double phase=6.283185307179586476925286766559*
        ((2*R/C.c-(p[4]-p[0]))*(C.fL+.5*C.k*(ul+ue))+
        p[12]*ul-comp-p[13]*q);
    const double u=(frequency-p[14])/C.df+1;
    const double jd=floor(u);
    if (jd<1 || jd>=4096) return (float2)(0,0);
    const int j=(int)jd-1;
    const float w=(float)(u-jd);
    const float2 a=data[dataOffset+j],b=data[dataOffset+j+1];
    const float zr=(1-w)*a.x+w*b.x,zi=(1-w)*a.y+w*b.y;
    double co;double s=sincos(phase,&co);
    const float pr=(float)co,pi=(float)(-s);
    return (float2)(zr*pr-zi*pi,zr*pi+zi*pr);
}


__kernel void bp_tile(__global const float2 *data,__global const double* table,__global float2* acc,__global const double* gx,__global const double* gy,int first,int count,int target0,int batch,double c,double fl,double k,double tp,double df){
 int i=get_global_id(0),t=target0+get_global_id(1);if(i>=count)return;
 int pixel=first+i;double x=gx[pixel%601],y=gy[pixel/601];
 Constants C={c,fl,k,tp,0,df,0,1200};float2 sum=(float2)(0,0);
 for(int p=0;p<10;p++)sum+=point_bp(x,y,table+(t*10+p)*20,data,(t*10+p)*4096,C);
 int ix=t*601*601+pixel;float2 block=sum/1200.0f;
 acc[ix]=batch==0?block:acc[ix]+block;
}

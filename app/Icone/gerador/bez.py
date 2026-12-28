import numpy as np
def bez(P,t):
    t=np.asarray(t)[:,None]; mt=1-t
    return mt**3*P[0]+3*mt*mt*t*P[1]+3*mt*t*t*P[2]+t**3*P[3]
def chord_params(D):
    d=np.r_[0,np.cumsum(np.linalg.norm(np.diff(D,axis=0),axis=1))]; return d/d[-1]
def fit_cubic(D,t1,t2,u):
    # least squares with fixed tangent directions (Schneider)
    A1=np.outer(3*(1-u)**2*u,t1); A2=np.outer(3*(1-u)*u**2,t2)
    C=np.zeros((2,2)); X=np.zeros(2)
    for i in range(len(u)):
        C[0,0]+=A1[i]@A1[i]; C[0,1]+=A1[i]@A2[i]; C[1,1]+=A2[i]@A2[i]
        tmp=D[i]-bez(np.array([D[0],D[0],D[-1],D[-1]]),[u[i]])[0]
        X[0]+=A1[i]@tmp; X[1]+=A2[i]@tmp
    C[1,0]=C[0,1]
    det=np.linalg.det(C)
    if abs(det)<1e-12: a1=a2=np.linalg.norm(D[-1]-D[0])/3
    else: a1,a2=np.linalg.solve(C,X)
    seg=np.linalg.norm(D[-1]-D[0])
    if a1<1e-6*seg or a2<1e-6*seg: a1=a2=seg/3
    return np.array([D[0],D[0]+a1*t1,D[-1]+a2*t2,D[-1]])
def reparam(D,P,u):
    out=[]
    for d,t in zip(D,u):
        Q=bez(P,[t])[0]
        d1=3*((1-t)**2*(P[1]-P[0])+2*(1-t)*t*(P[2]-P[1])+t*t*(P[3]-P[2]))
        d2=6*((1-t)*(P[2]-2*P[1]+P[0])+t*(P[3]-2*P[2]+P[1]))
        num=(Q-d)@d1; den=d1@d1+(Q-d)@d2
        out.append(t if den==0 else min(1,max(0,t-num/den)))
    return np.array(out)
def tangent_at(D,i,k=3):
    a=D[max(0,i-k)]; b=D[min(len(D)-1,i+k)]; v=b-a; return v/np.linalg.norm(v)
def fit_curve(D,tol=0.5,t1=None,t2=None):
    D=np.asarray(D,float)
    if t1 is None: t1=D[min(3,len(D)-1)]-D[0]; t1=t1/np.linalg.norm(t1)
    if t2 is None: t2=D[-1-min(3,len(D)-1)]-D[-1]; t2=t2/np.linalg.norm(t2)
    return _fit(D,t1,t2,tol)
def _fit(D,t1,t2,tol):
    u=chord_params(D)
    P=fit_cubic(D,t1,t2,u)
    for _ in range(20):
        u=reparam(D,P,u); P=fit_cubic(D,t1,t2,u)
    err=np.linalg.norm(bez(P,u)-D,axis=1); i=int(np.argmax(err))
    if err.max()<=tol or len(D)<8: return [P]
    i=min(max(i,3),len(D)-4)
    tc=tangent_at(D,i)
    return _fit(D[:i+1],t1,-tc,tol)+_fit(D[i:],tc,t2,tol)
def maxerr(D,segs):
    pts=np.vstack([bez(P,np.linspace(0,1,400)) for P in segs])
    return max(np.min(np.linalg.norm(pts-d,axis=1)) for d in D)

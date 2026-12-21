// Single-window renderer. All dimensions below are logical pixels at 96 DPI.
#include <intrin.h>
#include <math.h>
#include <stdlib.h>

typedef struct {
    double font, width, height, radius, gap, blur;
    double secFont, secGap, secWidth, secTop, divider;
} Metrics;

static const Metrics sizes[] = {
    {24,46,40,8,5,4,11,4,18,2.5,.75},
    {34,64,56,10,7,6,14,5,22,3.5,1},
    {48,90,78,13,9,7,20,6,31,5,1.25},
    {68,126,110,16,12,8,28,8,44,7,1.75}
};

typedef struct {
    HDC dc;
    HBITMAP bitmap;
    DWORD *pixels;
    int w,h;
} Surface;

typedef struct {
    Surface strip;
    int advance, top, height;
} Digits;

static Surface frame;
static DWORD *cards;
static Digits mainDigits, secondsDigits;
static const Metrics *m;
static int dpi, pad, top, tileW, tileH, secondTile, secondsX;
static int lastMinute, lastSecond;

// Keep repeated helpers out of line to stay within the PE section budget.
static __declspec(noinline) int px(double v) { return (int)(v*dpi/96 + .5); }

static __declspec(noinline) void release(Surface *s) {
    if (s->dc) DeleteDC(s->dc);
    if (s->bitmap) DeleteObject(s->bitmap);
    *s = (Surface){0};
}

static void cleanup(void) {
    release(&frame);
    release(&mainDigits.strip);
    release(&secondsDigits.strip);
    free(cards);
    cards = NULL;
}

static BOOL surface(Surface *s, int w, int h) {
    BITMAPINFO info = {0};
    info.bmiHeader = (BITMAPINFOHEADER){
        .biSize=sizeof(BITMAPINFOHEADER), .biWidth=w, .biHeight=-h,
        .biPlanes=1, .biBitCount=32, .biCompression=BI_RGB
    };
    s->w=w;
    s->h=h;
    s->dc=CreateCompatibleDC(NULL);
    s->bitmap=CreateDIBSection(NULL,&info,DIB_RGB_COLORS,(void**)&s->pixels,NULL,0);
    return s->dc && s->bitmap && SelectObject(s->dc,s->bitmap);
}

static BOOL ink(Surface *s, int y) {
    for (int x=0;x<s->w;x++) if (s->pixels[y*s->w+x]&255) return TRUE;
    return FALSE;
}

// Draw once with grayscale AA. Equal-width cells and a common ink box
// keep the baseline and digit positions stable when the time changes.
static BOOL atlas(Digits *d, int em, int maxWidth, BOOL bold) {
    Surface *s=&d->strip;
    if (!surface(s,10*maxWidth,em*3/2)) return FALSE;
    HFONT font=CreateFontW(-em,0,0,0,bold?FW_BOLD:FW_NORMAL,0,0,0,
        DEFAULT_CHARSET,0,0,ANTIALIASED_QUALITY,0,L"Segoe UI");
    if (!font) return FALSE;
    HGDIOBJ old=SelectObject(s->dc,font);
    SetTextColor(s->dc,RGB(255,255,255));
    SetBkColor(s->dc,0);
    SIZE extent={0};
    GetTextExtentPoint32W(s->dc,L"0",1,&extent);
    d->advance=min(maxWidth,extent.cx);
    // Segoe UI uses tabular digits. Place all ten in a single GDI run.
    int spacing[10];
    for (int i=0;i<10;i++) spacing[i]=maxWidth;
    BOOL ok=ExtTextOutW(s->dc,(maxWidth-extent.cx)/2,0,0,NULL,L"0123456789",10,spacing);
    GdiFlush();
    SelectObject(s->dc,old);
    DeleteObject(font);
    if (!ok) return FALSE;
    d->top=0;
    int bottom=min(s->h,extent.cy);
    while (d->top<bottom && !ink(s,d->top)) d->top++;
    while (bottom>d->top && !ink(s,bottom-1)) bottom--;
    d->height=bottom-d->top;
    return d->height>0 && d->advance>0;
}

// Premultiplied source-over for neutral colors.
static __declspec(noinline) void over(DWORD *p, int gray, int a) {
    int v=(gray*a+(*p&255)*(255-a)+127)/255;
    DWORD alpha=a+((*p>>24)*(255-a)+127)/255;
    *p=(alpha<<24)|v*0x010101;
}

static __declspec(noinline) double distanceToCard(double x, double y, double radius) {
    x=fabs(x)-tileW*.5+radius;
    y=fabs(y)-tileH*.5+radius;
    if (x<=0 || y<=0) return max(x,y)-radius;
    return sqrt(x*x+y*y)-radius;
}

static __declspec(noinline) double unit(double x) { return max(0.,min(x,1.)); }

static void background(void) {
    double r=px(m->radius), blur=px(m->blur);
    // Only the left edge needs distance calculations. The straight span
    // is constant, and both cards share the same mirrored edge profile.
    int line=px(1), shift=px(2);
    int span=pad+(int)r+line;
    int pitch=secondTile-pad;
    for (int y=0;y<frame.h;y++) {
        double dy=y+.5-top-tileH*.5;
        DWORD *row=cards+y*frame.w;
        // Between the rounded corners, only the first lower row changes.
        if (y!=top+tileH/2 && y>top+r+shift && y<top+tileH-r) {
            __movsd(row,row-frame.w,frame.w);
            continue;
        }
        for (int x=0;x<=span;x++) {
            double dx=pad+tileW*.5-x-.5;
            double edge=.5-distanceToCard(dx,dy,r);
            int fill=dy<0?22:10;
            int gray=fill+(int)((255-fill)*.12*unit(1+line-edge));
            DWORD color=0xff000000u|gray*0x010101;
            if (edge<1) {
                double t=unit(.5-distanceToCard(dx,dy-shift,r)/(2*blur));
                color=(DWORD)(89*t*t*(3-2*t))<<24;
                if (edge>0) over(&color,gray,(int)(255*edge));
            }
            row[x]=color;
        }
        for (int x=span+1;x<frame.w;x++) {
            int local=x-(x>=pad+(pitch+tileW)/2?pitch:0);
            int edge=min(local,2*pad+tileW-1-local);
            row[x]=edge<0?0:row[min(span,edge)];
        }
    }
}

static BOOL rebuild(int size, int scale, BOOL seconds, BOOL bold) {
    cleanup();
    dpi=scale;
    m=&sizes[size];
    pad=px(10);
    top=px(8);
    tileW=px(m->width);
    tileH=px(m->height);
    secondTile=pad+px(m->width+m->gap);
    secondsX=pad+px(2*m->width+m->gap+m->secGap);
    int width=px(2*m->width+m->gap+(seconds?m->secGap+m->secWidth:0));
    lastMinute=lastSecond=-1;
    if (!surface(&frame,width+2*pad,tileH+top+px(12)) ||
        !atlas(&mainDigits,px(m->font*1.30),tileW/2,bold) ||
        (seconds && !atlas(&secondsDigits,px(m->secFont),px(m->secWidth)/2,bold)))
        return FALSE;
    cards=malloc(frame.w*frame.h*sizeof(DWORD));
    if (!cards) return FALSE;
    background();
    return TRUE;
}

static void pair(Digits *d, int value, int center, int y, int gray, int opacity) {
    int cell=d->strip.w/10;
    for (int i=0;i<2;i++) {
        int digit=i?value%10:value/10;
        int left=center+(i-1)*d->advance-(cell-d->advance)/2;
        // Both cell boxes, including the seconds shadow, fit inside the padding.
        DWORD *src=d->strip.pixels+d->top*d->strip.w+digit*cell;
        DWORD *dst=frame.pixels+y*frame.w+left;
        for (int row=0;row<d->height;row++) {
            for (int x=0;x<cell;x++) {
                unsigned a=src[x]&255;
                if (!a) continue;
                if (!gray) {
                    // Only black card shadow or transparent pixels can lie below.
                    a=a*opacity/255;
                    dst[x]=(a+((dst[x]>>24)*(255-a)+127)/255)<<24;
                } else if (a==255) dst[x]=0xffffffff;
                else over(dst+x,255,a);
            }
            src+=d->strip.w;
            dst+=frame.w;
        }
    }
}

// Restore only the changed rectangle. Use rep movsd to avoid a CRT call
// for each short scanline.
static __declspec(noinline) void restore(int left, int y, int width, int height) {
    for (int i=0;i<height;i++) {
        int pos=(y+i)*frame.w+left;
        __movsd(frame.pixels+pos,cards+pos,width);
    }
}

static void tile(int left, int value) {
    if (lastMinute>=0) restore(left,top,tileW,tileH);
    pair(&mainDigits,value,left+tileW/2,top+(tileH-mainDigits.height)/2,255,255);
    double thickness=m->divider*dpi/96;
    int y=top+(int)((tileH-thickness+1)/2);
    int inset=px(1);
    for (int x=left+inset;x<left+tileW-inset;x++) {
        over(frame.pixels+(y-1)*frame.w+x,255,13);
        for (int i=0;i<thickness;i++)
            over(frame.pixels+(y+i)*frame.w+x,0,(int)(255*unit(thickness-i)));
    }
}

static BOOL render(SYSTEMTIME t, BOOL seconds) {
    int minute=t.wHour*60+t.wMinute;
    if (minute==lastMinute && (!seconds || lastSecond==t.wSecond)) return FALSE;

    if (lastMinute<0) __movsd(frame.pixels,cards,frame.w*frame.h);
    if (lastMinute<0 || lastMinute/60!=t.wHour) {
        tile(pad,t.wHour);
    }
    if (minute!=lastMinute) {
        tile(secondTile,t.wMinute);
        lastMinute=minute;
    }
    if (seconds && lastSecond!=t.wSecond) {
        int x=secondsX+px(m->secWidth)/2, y=top+px(m->secTop);
        int radius=px(2);
        int left=secondTile+tileW;
        if (lastSecond>=0) restore(left,y-radius,frame.w-left,secondsDigits.height+2*radius+px(1));
        for (int j=-radius;j<=radius;j++) for (int i=-radius;i<=radius;i++) {
            int r2=i*i+j*j;
            if (r2<=radius*radius)
                pair(&secondsDigits,t.wSecond,x+i,y+j+px(1),0,255/(1+r2));
        }
        pair(&secondsDigits,t.wSecond,x,y,255,255);
        lastSecond=t.wSecond;
    }
    return TRUE;
}

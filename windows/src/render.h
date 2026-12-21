// Single-window renderer. All dimensions below are logical pixels at 96 DPI.
#include <math.h>
#include <stdlib.h>
#include <string.h>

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
static Metrics m;
static int dpi, pad, top, tileW, tileH, secondTile, secondsX;
static int lastMinute, lastSecond;

static int px(double v) { return (int)(v*dpi/96 + .5); }

static void release(Surface *s) {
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

// Draw once with grayscale AA. Equal-width cells and a common ink box
// keep the baseline and digit positions stable when the time changes.
static BOOL atlas(Digits *d, int em, int maxWidth, BOOL bold) {
    Surface *s=&d->strip;
    if (!surface(s,10*maxWidth,2*em)) return FALSE;
    HFONT font=CreateFontW(-em,0,0,0,bold?FW_BOLD:FW_NORMAL,0,0,0,
        DEFAULT_CHARSET,0,0,ANTIALIASED_QUALITY,0,L"Segoe UI");
    if (!font) return FALSE;
    HGDIOBJ old=SelectObject(s->dc,font);
    SetTextColor(s->dc,RGB(255,255,255));
    SetBkColor(s->dc,0);
    PatBlt(s->dc,0,0,s->w,s->h,BLACKNESS);
    SIZE extent={0};
    GetTextExtentPoint32W(s->dc,L"0",1,&extent);
    d->advance=min(maxWidth,extent.cx);
    for (int i=0;i<10;i++) {
        WCHAR c=L'0'+i;
        RECT cell={i*maxWidth,0,(i+1)*maxWidth,s->h};
        DrawTextW(s->dc,&c,1,&cell,DT_CENTER|DT_SINGLELINE);
    }
    GdiFlush();
    SelectObject(s->dc,old);
    DeleteObject(font);
    d->top=s->h;
    int bottom=0;
    for (int i=0;i<s->w*s->h;i++) if (s->pixels[i]&255) {
        d->top=min(d->top,i/s->w);
        bottom=i/s->w+1;
    }
    d->height=bottom-d->top;
    return d->height>0 && d->advance>0;
}

// Premultiplied source-over for neutral colors.
static void over(DWORD *p, int gray, int a) {
    int v=(gray*a+(*p&255)*(255-a)+127)/255;
    DWORD alpha=a+((*p>>24)*(255-a)+127)/255;
    *p=(alpha<<24)|v*0x010101;
}

static double distanceToCard(double x, double y, double radius) {
    x=fabs(x)-tileW*.5+radius;
    y=fabs(y)-tileH*.5+radius;
    if (x<=0 || y<=0) return max(x,y)-radius;
    return sqrt(x*x+y*y)-radius;
}

static double unit(double x) { return max(0.,min(x,1.)); }

static void background(void) {
    double r=px(m.radius), blur=px(m.blur);
    for (int y=0;y<frame.h;y++) for (int x=0;x<frame.w;x++) {
        double dy=y+.5-top-tileH*.5;
        DWORD *p=cards+y*frame.w+x;
        double dx=min(fabs(x+.5-pad-tileW*.5),fabs(x+.5-secondTile-tileW*.5));
        double t=unit(.5-distanceToCard(dx,dy-px(2),r)/(2*blur));
        over(p,0,(int)(89*t*t*(3-2*t)));
        double edge=.5-distanceToCard(dx,dy,r);
        int fill=dy<0?22:10;
        int gray=fill+(int)((255-fill)*.12*unit(1+px(1)-edge));
        over(p,gray,(int)(255*unit(edge)));
    }
}

static BOOL rebuild(int size, int scale, BOOL seconds, BOOL bold) {
    cleanup();
    dpi=scale;
    m=sizes[size];
    pad=px(10);
    top=px(8);
    tileW=px(m.width);
    tileH=px(m.height);
    secondTile=pad+px(m.width+m.gap);
    secondsX=pad+px(2*m.width+m.gap+m.secGap);
    int width=px(2*m.width+m.gap+(seconds?m.secGap+m.secWidth:0));
    lastMinute=lastSecond=-1;
    if (!surface(&frame,width+2*pad,tileH+top+px(12)) ||
        !atlas(&mainDigits,px(m.font*1.30),tileW/2,bold) ||
        (seconds && !atlas(&secondsDigits,px(m.secFont),px(m.secWidth)/2,bold)))
        return FALSE;
    cards=calloc(frame.w*frame.h,sizeof(DWORD));
    if (!cards) return FALSE;
    background();
    return TRUE;
}

static void pair(Digits *d, int value, int center, int y, int gray, int opacity) {
    int cell=d->strip.w/10;
    for (int i=0;i<2;i++) {
        int digit=i?value%10:value/10;
        int left=center+(i-1)*d->advance-(cell-d->advance)/2;
        for (int row=0;row<d->height;row++) {
            if ((unsigned)(row+y)>=(unsigned)frame.h) continue;
            DWORD *src=d->strip.pixels+(row+d->top)*d->strip.w+digit*cell;
            for (int x=0;x<cell;x++) if ((unsigned)(left+x)<(unsigned)frame.w)
                over(frame.pixels+(row+y)*frame.w+left+x,gray,(src[x]&255)*opacity/255);
        }
    }
}

static void tile(int left, int value) {
    pair(&mainDigits,value,left+tileW/2,top+(tileH-mainDigits.height)/2,255,255);
    double thickness=m.divider*dpi/96;
    int y=top+(int)((tileH-thickness+1)/2);
    for (int x=left+px(1);x<left+tileW-px(1);x++) {
        over(frame.pixels+(y-1)*frame.w+x,255,13);
        for (int i=0;i<thickness;i++)
            over(frame.pixels+(y+i)*frame.w+x,0,(int)(255*unit(thickness-i)));
    }
}

static BOOL render(SYSTEMTIME t, BOOL seconds) {
    int minute=t.wHour*60+t.wMinute;
    if (minute!=lastMinute) {
        memcpy(frame.pixels,cards,frame.w*frame.h*sizeof(DWORD));
        tile(pad,t.wHour);
        tile(secondTile,t.wMinute);
        lastMinute=minute;
    } else {
        if (!seconds || lastSecond==t.wSecond) return FALSE;
        int start=secondTile+tileW;
        for (int y=0;y<frame.h;y++) {
            int pos=y*frame.w+start;
            memcpy(frame.pixels+pos,cards+pos,(frame.w-start)*sizeof(DWORD));
        }
    }
    if (seconds) {
        int x=secondsX+px(m.secWidth)/2, y=top+px(m.secTop);
        int radius=px(2);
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

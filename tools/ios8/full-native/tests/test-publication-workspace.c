#include "../RBSpread.h"
#include "../RBPackageInspection.h"
#include <assert.h>
#include <stdio.h>

static RBPackageStatus profile(const char *spine, bool workspace) {
    char text[2048];
    int n = snprintf(text,sizeof text,"<package version='3.0'><metadata>"
        "<meta property='rendition:layout'>pre-paginated</meta></metadata>"
        "<manifest><item id='p' href='a.svg' media-type='image/svg+xml' media-overlay='s'/>"
        "<item id='s' href='a.smil' media-type='application/smil+xml'/></manifest>"
        "<spine>%s</spine></package>",spine);
    xmlDocPtr d=RBParsePackageXML(text,(size_t)n);
    assert(d);
    RBPackageInspection result=RBInspectPackageProfile(d,false,workspace,NULL,NULL);
    xmlFreeDoc(d);
    return result.status;
}
int main(void) {
    const char *fonts="<encryption xmlns:x='http://www.w3.org/2001/04/xmlenc#'>"
        "<x:EncryptedData><x:EncryptionMethod Algorithm='http://www.idpf.org/2008/embedding'/>"
        "<x:CipherData><x:CipherReference URI='fonts/serif.otf'/></x:CipherData></x:EncryptedData></encryption>";
    xmlDocPtr xml=RBParsePackageXML(fonts,strlen(fonts));
    assert(RBPackageOnlyObfuscatedFonts(xml));xmlFreeDoc(xml);
    const char *unknown="<encryption/>";
    xml=RBParsePackageXML(unknown,strlen(unknown));assert(!RBPackageOnlyObfuscatedFonts(xml));xmlFreeDoc(xml);
    const char *repeated="<itemref idref='p'/><itemref idref='p' linear='no'/>";
    assert(profile(repeated,true)==RBPackageSupported);
    assert(profile(repeated,false)==RBPackageUnsupported);
    assert(profile("<itemref idref='unknown'/>",true)==RBPackageCorrupt);
    RBPageSpec p[9];
    for(size_t i=0;i<9;i++) p[i]=(RBPageSpec){true,true,true,RBPageAutomatic};
    RBSpread s=RBSpreadContaining(p,9,0,false,true);
    assert(s.begin==0&&s.end==1&&s.first==RBPageCenter);
    s=RBSpreadContaining(p,9,2,false,true);
    assert(s.begin==1&&s.end==3&&s.first==RBPageLeft);
    s=RBSpreadContaining(p,9,2,true,true);
    assert(s.begin==1&&s.end==3&&s.first==RBPageRight);
    p[2].side=RBPageLeft;
    p[4].fixed=false;p[5].pairable=false;p[6].linear=false;p[7].side=RBPageRight;
    s=RBSpreadContaining(p,9,1,false,true);assert(s.begin==1&&s.end==2);
    s=RBSpreadContaining(p,9,3,false,true);assert(s.begin==2&&s.end==4);
    s=RBSpreadContaining(p,9,2,true,true);assert(s.begin==1&&s.end==3);
    for(size_t i=4;i<8;i++){
        s=RBSpreadContaining(p,9,i,false,true);
        assert(s.begin==i&&s.end==i+1&&s.first==(i==7?RBPageRight:RBPageCenter));
    }
    s=RBSpreadContaining(p,9,3,false,false);assert(s.begin==3&&s.end==4&&s.first==RBPageCenter);
    assert(RBSpreadContaining(NULL,9,0,true,true).end==0);
    puts("PASS workspace package profile, occurrences, spread policy and RTL");
}

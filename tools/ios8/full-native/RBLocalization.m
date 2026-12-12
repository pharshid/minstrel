#import "RBLocalization.h"
#import "RBLocalizationPO.h"
#import "RBReaderStyle.h"
#import "RBUserGuide.h"
#import "RBWelcome.h"
#import <objc/runtime.h>
#import <fcntl.h>
#import <sys/stat.h>
#import <unistd.h>
#import <errno.h>

NSString *const RBLocalizationDidChangeNotification=@"RBLocalizationDidChangeNotification";
static NSString *const RBSelectedLanguage=@"RBInterfaceLanguage-v1";

@interface RBTranslation : NSObject
@property(nonatomic,copy) NSString *code;
@property(nonatomic,copy) NSDictionary *messages;
@property(nonatomic) unsigned rule;
@end
@implementation RBTranslation
@end

@interface RBPOReader : NSObject
@property(nonatomic,strong) NSMutableDictionary *values;
@property(nonatomic,strong) NSMutableSet *seen;
@property(nonatomic,strong) NSDictionary *keys;
@end
@implementation RBPOReader
@end

static int RBCollectMessage(void *context,const RBPOEntry *entry){
    RBPOReader *reader=(__bridge RBPOReader *)context;
    NSString *key=[NSString stringWithUTF8String:entry->idText];
    NSString *plural=[NSString stringWithUTF8String:entry->plural];
    if(!key||!plural||[reader.seen containsObject:key])return 0;
    [reader.seen addObject:key];
    if(!reader.keys){reader.values[key]=plural;return 1;}
    // Ignore keys from other versions. Require the exact plural source as
    // well, so switching from singular to plural cannot change argument types.
    if(!reader.keys[key]||!entry->value[0][0])return 1;
    if(![reader.keys[key] isEqual:plural])return 0;
    NSMutableArray *forms=[NSMutableArray arrayWithCapacity:entry->count];
    for(unsigned i=0;i<entry->count;i++){
        NSString *value=[NSString stringWithUTF8String:entry->value[i]];
        if(![value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].length)return 0;
        [forms addObject:value];
    }
    reader.values[key]=[forms copy];
    return 1;
}

static NSString *RBTemplatePath(void){
    return [[NSBundle mainBundle] pathForResource:@"TranslationTemplate" ofType:@"pot"];
}
static NSDictionary *RBSourceKeys(void){
    static NSDictionary *keys;
    static dispatch_once_t once;
    dispatch_once(&once,^{
        NSString *path=RBTemplatePath();
        NSData *data=path?[NSData dataWithContentsOfFile:path]:nil;
        RBPOReader *reader=[RBPOReader new];
        reader.values=[NSMutableDictionary dictionary];reader.seen=[NSMutableSet set];
        RBPOInfo info;
        if(data&&RBPORead(data.bytes,data.length,RBCollectMessage,(__bridge void *)reader,&info)==RBPOGood)
            keys=[reader.values copy];
        if(!keys)keys=@{};
    });
    return keys;
}
static RBTranslation *RBDecodePack(NSData *data,RBPOResult *error,unsigned *line){
    RBPOReader *reader=[RBPOReader new];reader.keys=RBSourceKeys();
    reader.values=[NSMutableDictionary dictionary];reader.seen=[NSMutableSet set];
    RBPOInfo info;
    RBPOResult result=RBPORead(data.bytes,data.length,RBCollectMessage,(__bridge void *)reader,&info);
    if(error)*error=result;
    if(line)*line=info.line;
    if(result!=RBPOGood||!reader.values.count)return nil;
    RBTranslation *pack=[RBTranslation new];
    pack.messages=reader.values;pack.rule=info.rule;
    pack.code=[NSString stringWithUTF8String:info.language];
    return pack;
}
static NSString *RBLibraryFolder(void){
    NSString *support=NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory,NSUserDomainMask,YES).firstObject;
    return [support stringByAppendingPathComponent:@"Minstrel/Translations"];
}
static NSString *RBPackPathIn(NSString *folder,NSString *code){
    char canonical[33];
    if(!code.length||code.length>32||!code.UTF8String||!RBPOLanguage(canonical,code.UTF8String)||
       ![[NSString stringWithUTF8String:canonical] isEqual:code])return nil;
    return [folder stringByAppendingPathComponent:[code stringByAppendingPathExtension:@"po"]];
}
static NSString *RBPackPath(NSString *code){return RBPackPathIn(RBLibraryFolder(),code);}
static BOOL RBWritePack(NSString *folder,NSString *code,NSData *bytes){
    NSString *path=RBPackPathIn(folder,code);
    return path&&bytes.length&&[[NSFileManager defaultManager] createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil]&&
           [bytes writeToFile:path options:NSDataWritingAtomic error:nil];
}
static BOOL RBRemovePack(NSString *folder,NSString *code){
    NSString *path=RBPackPathIn(folder,code);
    NSFileManager *fm=[NSFileManager defaultManager];
    return path&&(![fm fileExistsAtPath:path]||[fm removeItemAtPath:path error:nil]);
}
// Pin the opened regular file, bound allocation before reading and install
// exactly the bytes previewed, even if File Sharing replaces the source.
static NSData *RBReadPack(NSString *path){
    if(!path.length)return nil;
    int fd=open(path.fileSystemRepresentation,O_RDONLY|O_NOFOLLOW|O_NONBLOCK);
    if(fd<0)return nil;
    struct stat s;
    NSMutableData *data=nil;
    if(!fstat(fd,&s)&&S_ISREG(s.st_mode)&&s.st_size>0&&s.st_size<=RBPOFileLimit){
        data=[NSMutableData dataWithLength:(NSUInteger)s.st_size];
        size_t used=0;
        while(used<data.length){
            ssize_t n=read(fd,(char *)data.mutableBytes+used,data.length-used);
            if(n<0&&errno==EINTR)continue;
            if(n<=0){data=nil;break;}
            used+=(size_t)n;
        }
    }
    close(fd);return data;
}

static RBTranslation *RBCurrentLanguage;
static RBTranslation *RBCurrentPack(void){
    static dispatch_once_t once;
    dispatch_once(&once,^{
        NSString *code=[[NSUserDefaults standardUserDefaults] stringForKey:RBSelectedLanguage];
        NSData *data=RBReadPack(RBPackPath(code));
        RBTranslation *pack=data?RBDecodePack(data,NULL,NULL):nil;
        if([pack.code isEqual:code])RBCurrentLanguage=pack;
    });
    @synchronized([RBTranslation class]){return RBCurrentLanguage;}
}
static NSString *RBTranslatedText(RBTranslation *pack,NSString *english){
    if(!english.length)return english;
    NSArray *translations=pack.messages[english];
    return translations.count==1?translations[0]:english;
}
NSString *RBL(NSString *english){return RBTranslatedText(RBCurrentPack(),english);}
static NSString *RBTranslatedPlural(RBTranslation *pack,NSString *singular,NSString *plural,NSUInteger count){
    NSArray *forms=pack.messages[singular];
    if(forms.count&&[RBSourceKeys()[singular] isEqual:plural]){
        unsigned i=RBPOIndex(pack.rule,count);
        if(i<forms.count)return forms[i];
    }
    return count==1?singular:plural;
}
NSString *RBLPlural(NSString *singular,NSString *plural,NSUInteger count){
    return RBTranslatedPlural(RBCurrentPack(),singular,plural,count);
}
NSLocale *RBInterfaceLocale(void){
    NSString *code=RBCurrentPack().code;
    return code?[[NSLocale alloc] initWithLocaleIdentifier:code]:[NSLocale currentLocale];
}
NSString *RBLNumber(NSNumber *value){
    NSNumberFormatter *f=[NSNumberFormatter new];
    f.locale=RBInterfaceLocale();f.numberStyle=NSNumberFormatterDecimalStyle;
    return [f stringFromNumber:value]?:value.stringValue;
}
NSString *RBLDate(NSDate *date){
    NSDateFormatter *f=[NSDateFormatter new];f.locale=RBInterfaceLocale();
    f.dateStyle=NSDateFormatterMediumStyle;f.timeStyle=NSDateFormatterShortStyle;
    return [f stringFromDate:date]?:@"";
}
BOOL RBInterfaceIsRTL(void){
    NSString *code=RBCurrentPack().code;
    return code.length&&[NSLocale characterDirectionForLanguage:[code componentsSeparatedByString:@"-"].firstObject]==NSLocaleLanguageDirectionRightToLeft;
}

// Only bind static UIKit properties explicitly selected by the stage compiler.
// A reused cell or text that has since changed is left alone at the next switch.
static char RBBindingKey;
static NSHashTable *RBTargets;
static void RBBind(id target,NSString *field,NSString *key,NSString *shown){
    if(!target||!key||!shown)return;
    NSMutableDictionary *bindings=objc_getAssociatedObject(target,&RBBindingKey);
    if(!bindings){
        if(!RBTargets)RBTargets=[NSHashTable weakObjectsHashTable];
        [RBTargets addObject:target];bindings=[NSMutableDictionary dictionary];
        objc_setAssociatedObject(target,&RBBindingKey,bindings,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    bindings[field]=@[key,shown];
}
static void RBApplyLanguage(id target,NSString *field,NSString *english,RBTranslation *pack){
    if(!target)return;
    NSString *shown=RBTranslatedText(pack,english);
    if([field isEqual:@"normalTitle"])[(UIButton *)target setTitle:shown forState:UIControlStateNormal];
    else [target setValue:shown forKey:field];
    RBBind(target,field,english,shown);
}
void RBLSet(id target,NSString *field,NSString *english){
    RBApplyLanguage(target,field,english,RBCurrentPack());
}
UIButton *RBLTrackButton(UIButton *button,NSString *title,NSString *label){
    RBBind(button,@"normalTitle",title,[button titleForState:UIControlStateNormal]);
    RBBind(button,@"accessibilityLabel",label,button.accessibilityLabel);
    return button;
}
void RBLStyleActionButton(UIButton *button,NSString *icon,NSString *title,NSString *label){
    NSString *text=RBL(title),*accessibility=RBL(label);
    RBStyleActionButton(button,icon,text,accessibility);
    RBBind(button,@"normalTitle",title,text);
    RBBind(button,@"accessibilityLabel",label,accessibility);
}
static void RBRefreshTarget(id target,RBTranslation *pack){
    NSMutableDictionary *bindings=objc_getAssociatedObject(target,&RBBindingKey);
    for(NSString *field in bindings.allKeys){
        NSArray *pair=bindings[field];
        NSString *shown=[field isEqual:@"normalTitle"]?[(UIButton *)target titleForState:UIControlStateNormal]:[target valueForKey:field];
        if([shown isEqual:pair[1]])RBApplyLanguage(target,field,pair[0],pack);
        else [bindings removeObjectForKey:field];
    }
}
void RBRefreshLocalizedControls(UIViewController *controller){
    RBTranslation *pack=RBCurrentPack();
    for(id target in RBTargets.allObjects)RBRefreshTarget(target,pack);
    if(controller.isViewLoaded)[controller.view setNeedsLayout];
}
static void RBActivate(RBTranslation *pack){
    (void)RBCurrentPack();
    @synchronized([RBTranslation class]){RBCurrentLanguage=pack;}
    NSUserDefaults *defaults=[NSUserDefaults standardUserDefaults];
    if(pack)[defaults setObject:pack.code forKey:RBSelectedLanguage];
    else [defaults removeObjectForKey:RBSelectedLanguage];
    RBRefreshLocalizedControls([UIApplication sharedApplication].keyWindow.rootViewController);
    [[NSNotificationCenter defaultCenter] postNotificationName:RBLocalizationDidChangeNotification object:nil];
}

// The language picker always keeps a literal English recovery row. A pack
// cannot rename it or change the language codes shown beside installed packs.
@interface RBLanguageController ()
@property(nonatomic,copy) NSArray *sections,*headings;
@property(nonatomic,strong) RBTranslation *preview;
@property(nonatomic,strong) NSData *previewData;
@property(nonatomic,copy) NSString *message;
@property(nonatomic) BOOL busy;
@end

static NSString *RBPOMessage(RBPOResult result){
    switch(result){
        case RBPOSize:return RBL(@"Choose a nonempty PO file up to 1 MiB. Keep each entry below 8 KiB.");
        case RBPOEncoding:return RBL(@"Save the file as UTF-8 and declare UTF-8 in the Content-Type header.");
        case RBPOHeader:return RBL(@"Start with the template header. Include a language code such as fr or pt-BR.");
        case RBPOPlural:return RBL(@"Check the plural rule and include one translated form for each index.");
        case RBPOFormat:return RBL(@"Keep the original format placeholders in the same order.");
        case RBPOCallback:return RBL(@"Check for duplicate keys, blank labels or changed plural source text.");
        case RBPOGood:return RBL(@"No translated entries matched this version. Use its translation template.");
        default:return RBL(@"Check the quotation marks and entry order in the PO file.");
    }
}

@implementation RBLanguageController
- (instancetype)init {return [super initWithStyle:UITableViewStyleGrouped];}
- (void)viewDidLoad {
    [super viewDidLoad];RBStyleTableView(self.tableView);
    RBStyleNavigationController(self.navigationController);
    if(self.navigationController.viewControllers.firstObject==self)
        self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(close)];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(typeChanged:) name:UIContentSizeCategoryDidChangeNotification object:nil];
}
- (void)viewWillAppear:(BOOL)animated {[super viewWillAppear:animated];[self reloadList];}
- (void)dealloc {[[NSNotificationCenter defaultCenter] removeObserver:self];}
- (void)close {[self dismissViewControllerAnimated:YES completion:nil];}
- (void)typeChanged:(NSNotification *)note {[self.tableView reloadData];}

- (NSArray *)poFilesIn:(NSString *)folder {
    NSFileManager *fm=[NSFileManager defaultManager];
    NSArray *names=[fm contentsOfDirectoryAtPath:folder error:nil];
    NSMutableArray *paths=[NSMutableArray array];
    for(NSString *name in names){
        if(![name.pathExtension.lowercaseString isEqual:@"po"]||[name hasPrefix:@"."])continue;
        NSString *path=[folder stringByAppendingPathComponent:name];
        if(![[fm attributesOfItemAtPath:path error:nil][NSFileType] isEqual:NSFileTypeRegular])continue;
        [paths addObject:path];
        if(paths.count>=128)break;
    }
    return [paths sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
}
- (void)reloadList {
    NSMutableArray *sections=[NSMutableArray array],*headings=[NSMutableArray array];
    if(self.message.length){
        [headings addObject:RBL(@"Status")];[sections addObject:@[@{@"text":self.message}]];
    }
    if(self.preview){
        self.title=RBL(@"Translation preview");
        [headings addObject:self.preview.code];
        NSString *counts=[NSString stringWithFormat:RBL(@"%@ of %@ entries translated. Missing entries use English."),
            RBLNumber(@(self.preview.messages.count)),RBLNumber(@(RBSourceKeys().count))];
        BOOL exists=[[NSFileManager defaultManager] fileExistsAtPath:RBPackPath(self.preview.code)];
        [sections addObject:@[@{@"text":counts},
            @{@"text":exists?RBL(@"Replace this language and use it"):RBL(@"Install and use"),@"action":@"install"},
            @{@"text":RBL(@"Cancel"),@"action":@"cancel"}]];
        NSMutableArray *samples=[NSMutableArray array];
        NSArray *keys=[self.preview.messages.allKeys sortedArrayUsingSelector:@selector(compare:)];
        for(NSString *key in keys){
            if(samples.count>=8)break;
            if(key.length>120&&samples.count)continue;
            [samples addObject:@{@"text":[NSString stringWithFormat:@"%@\n%@",key,[self.preview.messages[key] componentsJoinedByString:@" / "]]}];
        }
        [headings addObject:RBL(@"Examples")];[sections addObject:samples];
    }else{
        self.title=RBL(@"Language");
        NSString *code=RBCurrentPack().code;
        NSMutableArray *languages=[NSMutableArray arrayWithObject:@{@"text":@"English",@"action":@"english",@"selected":@(!code)}];
        for(NSString *path in [self poFilesIn:RBLibraryFolder()]){
            NSString *key=path.lastPathComponent.stringByDeletingPathExtension;
            if(![RBPackPath(key) isEqual:path])continue;
            NSString *name=[[NSLocale currentLocale] displayNameForKey:NSLocaleIdentifier value:key]?:key;
            [languages addObject:@{@"text":[NSString stringWithFormat:@"%@  ·  %@",name,key],@"action":@"use",@"path":path,@"selected":@([key isEqual:code])}];
        }
        [headings addObject:RBL(@"Interface language")];[sections addObject:languages];
        NSString *documents=NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject;
        NSMutableArray *imports=[NSMutableArray array];
        for(NSString *folder in @[documents,[documents stringByAppendingPathComponent:@"Inbox"]]){
            for(NSString *path in [self poFilesIn:folder]){
                NSString *label=[path substringFromIndex:documents.length+1];
                [imports addObject:@{@"text":label,@"path":path,@"action":@"preview"}];
            }
        }
        if(!imports.count)[imports addObject:@{@"text":RBL(@"Use File Sharing to copy a UTF-8 .po file into Documents, then tap Refresh.")}];
        [imports addObject:@{@"text":RBL(@"Refresh"),@"action":@"refresh"}];
        [imports addObject:@{@"text":RBL(@"Save translation template to Documents"),@"action":@"template"}];
        [headings addObject:RBL(@"Import a translation")];[sections addObject:imports];
        if(code.length){
            [headings addObject:code];
            [sections addObject:@[@{@"text":RBL(@"Remove active translation"),@"action":@"remove"}]];
        }
    }
    self.sections=sections;self.headings=headings;
    [self.tableView reloadData];
    [self.tableView setContentOffset:CGPointMake(0,-self.tableView.contentInset.top) animated:NO];
}
- (void)showMessage:(NSString *)message {
    self.message=message;[self reloadList];
    if(message.length)UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification,message);
}
- (void)openPack:(NSDictionary *)row {
    if(self.busy)return;
    self.busy=YES;self.tableView.userInteractionEnabled=NO;
    NSString *path=row[@"path"];
    BOOL preview=[row[@"action"] isEqual:@"preview"];
    __weak RBLanguageController *owner=self;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{@autoreleasepool{
        NSData *bytes=RBReadPack(path);
        RBPOResult result=RBPOSize;unsigned line=0;
        RBTranslation *pack=bytes?RBDecodePack(bytes,&result,&line):nil;
        dispatch_async(dispatch_get_main_queue(),^{
            RBLanguageController *screen=owner;
            if(!screen)return;
            screen.busy=NO;screen.tableView.userInteractionEnabled=YES;
            if(!screen.view.window)return;
            if(!pack||(!preview&&![RBPackPath(pack.code) isEqual:path])){
                NSString *reason=RBPOMessage(result);
                if(line&&result!=RBPOGood)reason=[NSString stringWithFormat:RBL(@"Near line %@. %@"),RBLNumber(@(line)),reason];
                [screen showMessage:reason];return;
            }
            if(preview){
                screen.preview=pack;screen.previewData=bytes;
                [screen showMessage:nil];
                UIAccessibilityPostNotification(UIAccessibilityScreenChangedNotification,nil);
            }else{
                RBActivate(pack);[screen showMessage:RBL(@"Language changed.")];
            }
        });
    }});
}
- (void)saveTemplate {
    NSString *documents=NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject;
    NSString *path=[documents stringByAppendingPathComponent:@"Minstrel-TranslationTemplate.pot"];
    NSString *source=RBTemplatePath();NSData *data=source?[NSData dataWithContentsOfFile:source]:nil;
    if(data.length&&([data isEqual:RBReadPack(path)]||[data writeToFile:path options:NSDataWritingWithoutOverwriting error:nil]))
        [self showMessage:RBL(@"Minstrel-TranslationTemplate.pot is in Documents. Edit a copy and save it with a .po extension.")];
    else [self showMessage:RBL(@"Could not save the template. Check free space and move any older template out of Documents.")];
}
- (void)install {
    if(!RBWritePack(RBLibraryFolder(),self.preview.code,self.previewData)){
        [self showMessage:RBL(@"Could not install this language. Check free space and try again.")];return;
    }
    RBActivate(self.preview);self.preview=nil;self.previewData=nil;
    [self showMessage:RBL(@"Language changed.")];
}
- (void)confirmRemoval {
    NSString *key=RBCurrentPack().code;
    if(!key)return;
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:RBL(@"Remove active translation?")
        message:[NSString stringWithFormat:RBL(@"Remove %@ and return to English. The file in Documents stays on your device."),key] preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:RBL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    __weak RBLanguageController *owner=self;
    [alert addAction:[UIAlertAction actionWithTitle:RBL(@"Remove") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action){
        if(![RBCurrentPack().code isEqual:key])return;
        if(!RBRemovePack(RBLibraryFolder(),key)){
            [owner showMessage:RBL(@"The translation could not be removed.")];return;
        }
        RBActivate(nil);[owner showMessage:RBL(@"Translation removed.")];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {return self.sections.count;}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {return [self.sections[section] count];}
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {return self.headings[section];}
- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)index {
    NSString *text=self.sections[index.section][index.row][@"text"];
    UIFont *font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    CGSize size=[text sizeWithFont:font constrainedToSize:CGSizeMake(MAX(80,tableView.bounds.size.width-140),CGFLOAT_MAX) lineBreakMode:NSLineBreakByWordWrapping];
    return MAX(56,ceil(size.height)+28);
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)index {
    NSDictionary *row=self.sections[index.section][index.row];
    UITableViewCell *cell=[tableView dequeueReusableCellWithIdentifier:@"language"];
    if(!cell)cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"language"];
    RBStyleCell(cell);
    cell.textLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    cell.textLabel.numberOfLines=0;cell.textLabel.text=row[@"text"];
    cell.textLabel.textAlignment=NSTextAlignmentNatural;
    cell.textLabel.textColor=row[@"action"]?RBReaderAccent(nil):[UIColor darkTextColor];
    cell.selectionStyle=row[@"action"]?UITableViewCellSelectionStyleGray:UITableViewCellSelectionStyleNone;
    BOOL selected=[row[@"selected"] boolValue];
    cell.accessoryType=selected?UITableViewCellAccessoryCheckmark:([row[@"action"] isEqual:@"preview"]?UITableViewCellAccessoryDisclosureIndicator:UITableViewCellAccessoryNone);
    cell.accessibilityLabel=row[@"text"];
    cell.accessibilityTraits=(row[@"action"]?UIAccessibilityTraitButton:UIAccessibilityTraitStaticText)|(selected?UIAccessibilityTraitSelected:0);
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)index {
    [tableView deselectRowAtIndexPath:index animated:YES];
    NSDictionary *row=self.sections[index.section][index.row];NSString *action=row[@"action"];
    if([action isEqual:@"english"]){RBActivate(nil);[self showMessage:RBL(@"Language changed.")];}
    else if([action isEqual:@"install"])[self install];
    else if([action isEqual:@"template"])[self saveTemplate];
    else if([action isEqual:@"remove"])[self confirmRemoval];
    else if([action isEqual:@"preview"]||[action isEqual:@"use"])[self openPack:row];
    else if([action isEqual:@"refresh"]||[action isEqual:@"cancel"]){
        self.preview=nil;self.previewData=nil;
        [self showMessage:nil];
    }
}
@end

// Exercise the same parser, packaged keys, files and UIKit bindings used by
// Language. Keep both active preferences and all live controls untouched.
NSDictionary *RBLocalizationValidation(void) {
    if(![NSThread isMainThread])return @{@"ok":@NO,@"mainThread":@NO};
    NSString *source=@"msgid \"\"\nmsgstr \"\"\n"
        "\"Language: fr\\n\"\n"
        "\"Content-Type: text/plain; charset=UTF-8\\n\"\n"
        "\"Plural-Forms: nplurals=2; plural=(n > 1);\\n\"\n"
        "msgid \"Library\"\nmsgstr \"Bibliothèque\"\n"
        "msgid \"%@ topic\"\nmsgid_plural \"%@ topics\"\n"
        "msgstr[0] \"%@ sujet\"\nmsgstr[1] \"%@ sujets\"\n"
        "msgid \"Unused key from a different release\"\nmsgstr \"Autre\"\n"
        "#, fuzzy\nmsgid \"Language\"\nmsgstr \"Texte provisoire\"\n";
    NSData *bytes=[source dataUsingEncoding:NSUTF8StringEncoding];
    RBTranslation *pack=RBDecodePack(bytes,NULL,NULL);
    BOOL imported=[pack.code isEqual:@"fr"]&&pack.messages.count==2&&
        [RBTranslatedText(pack,@"Library") isEqual:@"Bibliothèque"]&&
        [RBTranslatedText(pack,@"Language") isEqual:@"Language"]&&
        [RBTranslatedPlural(pack,@"%@ topic",@"%@ topics",0) isEqual:@"%@ sujet"]&&
        [RBTranslatedPlural(pack,@"%@ topic",@"%@ topics",2) isEqual:@"%@ sujets"];
    BOOL invalid=YES;
    for(NSString *bad in @[
        [source stringByAppendingString:@"msgid \"Library\"\nmsgstr \"Duplicate\"\n"],
        [source stringByReplacingOccurrencesOfString:@"Bibliothèque" withString:@"  "],
        [source stringByReplacingOccurrencesOfString:@"Bibliothèque" withString:@"%n"],
        [source stringByReplacingOccurrencesOfString:@"Language: fr" withString:@"Language: ../x"],
        [source stringByReplacingOccurrencesOfString:@"msgid_plural \"%@ topics\"" withString:@"msgid_plural \"%@ choices\""]]){
        invalid=invalid&&!RBDecodePack([bad dataUsingEncoding:NSUTF8StringEncoding],NULL,NULL);
    }
    NSString *folder=[NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID UUID].UUIDString];
    NSString *path=RBPackPathIn(folder,pack.code);
    BOOL saved=pack&&RBWritePack(folder,pack.code,bytes);
    NSData *copy=saved?RBReadPack(path):nil;
    RBTranslation *reloaded=copy?RBDecodePack(copy,NULL,NULL):nil;
    BOOL files=[bytes isEqual:copy]&&[reloaded.messages isEqual:pack.messages]&&
        RBRemovePack(folder,pack.code)&&!RBReadPack(path);
    if([[NSFileManager defaultManager] fileExistsAtPath:folder])
        files=[[NSFileManager defaultManager] removeItemAtPath:folder error:nil]&&files;

    UILabel *label=[UILabel new];
    UIButton *button=[UIButton buttonWithType:UIButtonTypeCustom];
    RBApplyLanguage(label,@"text",@"Library",nil);
    RBApplyLanguage(button,@"normalTitle",@"Library",nil);
    RBApplyLanguage(button,@"accessibilityLabel",@"Library",nil);
    RBRefreshTarget(label,reloaded);RBRefreshTarget(button,reloaded);
    BOOL translated=[label.text isEqual:@"Bibliothèque"]&&[button.accessibilityLabel isEqual:@"Bibliothèque"]&&
        [[button titleForState:UIControlStateNormal] isEqual:@"Bibliothèque"];
    label.text=@"Title from publication";
    RBRefreshTarget(label,nil);RBRefreshTarget(button,nil);
    BOOL restored=[label.text isEqual:@"Title from publication"]&&[button.accessibilityLabel isEqual:@"Library"]&&
        [[button titleForState:UIControlStateNormal] isEqual:@"Library"];

    RBWelcomeController *welcome=[RBWelcomeController new];
    UIButton *next=nil,*back=nil;
    for(UIView *view in welcome.view.subviews){
        if([view.accessibilityIdentifier isEqual:@"welcome.next"])next=(UIButton *)view;
        if([view.accessibilityIdentifier isEqual:@"welcome.back"])back=(UIButton *)view;
    }
    BOOL tour=next&&back&&back.hidden&&welcome.navigationItem.rightBarButtonItem;
    [next sendActionsForControlEvents:UIControlEventTouchUpInside];
    tour=tour&&!back.hidden;
    [back sendActionsForControlEvents:UIControlEventTouchUpInside];
    tour=tour&&back.hidden;
    BOOL help=YES;
    for(NSString *name in @[@"reading",@"audio",@"language"]){
        UIViewController *topic=[RBUserGuideController helpForTopic:name];
        BOOL found=NO;
        for(UIView *view in topic.view.subviews){
            if([view isKindOfClass:[UITextView class]]&&[view.accessibilityIdentifier isEqual:@"guide-topic"])
                found=[(UITextView *)view text].length>0&&![(UITextView *)view isEditable];
        }
        help=help&&found;
    }
    return @{@"ok":@(imported&&invalid&&files&&translated&&restored&&tour&&help),
             @"templateKeys":@(RBSourceKeys().count),@"import":@(imported),@"invalidRejected":@(invalid),
             @"roundTrip":@(files),@"liveControls":@(translated),@"englishFallback":@(restored),
             @"introduction":@(tour),@"guide":@(help)};
}

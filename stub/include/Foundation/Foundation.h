// Minimal self-written declarations for cross-compiling on Linux.
// Only the surface MFSearchUnlock.m uses. Not Apple headers.
#ifndef MF_STUB_FOUNDATION_H
#define MF_STUB_FOUNDATION_H
typedef unsigned long size_t;
typedef long int64_t;
void *malloc(size_t size);
void free(void *ptr);

typedef signed char BOOL;
#define YES ((BOOL)1)
#define NO ((BOOL)0)
typedef long NSInteger;
typedef unsigned long NSUInteger;
typedef double NSTimeInterval;
typedef double CGFloat;
@class NSString, NSArray, NSDictionary, NSException;
typedef struct objc_selector *SEL;
typedef struct objc_class *Class;
typedef struct objc_object { Class isa; } *id;
#define nil ((id)0)
#define NULL ((void *)0)
#ifndef __unused
#define __unused __attribute__((unused))
#endif

// GCD (libSystem)
typedef struct dispatch_queue_s *dispatch_queue_t;
typedef int64_t dispatch_time_t;
typedef void (^dispatch_block_t)(void);
extern struct dispatch_queue_s _dispatch_main_q;
#define dispatch_get_main_queue() ((dispatch_queue_t)&_dispatch_main_q)
#define DISPATCH_TIME_NOW ((dispatch_time_t)0)
#define NSEC_PER_SEC 1000000000ull
dispatch_time_t dispatch_time(dispatch_time_t when, int64_t delta);
void dispatch_async(dispatch_queue_t q, dispatch_block_t block);
void dispatch_after(dispatch_time_t when, dispatch_queue_t q, dispatch_block_t block);

@protocol NSObject
- (BOOL)respondsToSelector:(SEL)aSelector;
@end

@interface NSObject <NSObject> {
    Class isa;
}
+ (id)alloc;
- (id)init;
+ (id)new;
- (Class)class;
+ (Class)class;
- (BOOL)respondsToSelector:(SEL)aSelector;
+ (BOOL)respondsToSelector:(SEL)aSelector;
- (id)performSelector:(SEL)aSelector;
+ (id)performSelector:(SEL)aSelector;
- (id)performSelector:(SEL)aSelector withObject:(id)object;
- (id)valueForKey:(NSString *)key;
- (id)methodSignatureForSelector:(SEL)aSelector;
- (BOOL)isKindOfClass:(Class)aClass;
@end

@interface NSString : NSObject
@property (readonly) NSUInteger length;
+ (id)stringWithFormat:(NSString *)format, ...;
- (BOOL)containsString:(NSString *)str;
- (BOOL)hasPrefix:(NSString *)str;
- (NSString *)substringFromIndex:(NSUInteger)from;
- (BOOL)isEqualToString:(NSString *)str;
- (id)copy;
@end

typedef struct {
    unsigned long state;
    id __unsafe_unretained *itemsPtr;
    unsigned long *mutationsPtr;
    unsigned long extra[5];
} NSFastEnumerationState;
@protocol NSFastEnumeration
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state
                                  objects:(id __unsafe_unretained [])buffer
                                    count:(NSUInteger)len;
@end

@interface NSArray<__covariant ObjectType> : NSObject <NSFastEnumeration>
@property (readonly) NSUInteger count;
@property (readonly, nullable) ObjectType firstObject;
+ (id)arrayWithObject:(id)object;
+ (id)arrayWithObjects:(const id *)objects count:(NSUInteger)cnt;
@end
@interface NSMutableArray<ObjectType> : NSArray<ObjectType>
- (void)addObject:(id)object;
@end
@interface NSSet<__covariant ObjectType> : NSObject <NSFastEnumeration>
@end

@interface NSUserDefaults : NSObject
@property (class, readonly, strong) NSUserDefaults *standardUserDefaults;
- (NSString *)stringForKey:(NSString *)key;
- (void)setObject:(id)value forKey:(NSString *)key;
- (NSInteger)integerForKey:(NSString *)key;
- (void)setInteger:(NSInteger)value forKey:(NSString *)key;
@end

@interface NSNotification : NSObject
@property (readonly, strong) id object;
@end
@interface NSNotificationCenter : NSObject
@property (class, readonly, strong) NSNotificationCenter *defaultCenter;
- (void)addObserver:(id)observer selector:(SEL)sel name:(NSString *)name object:(id)obj;
@end

@interface NSTimer : NSObject
+ (NSTimer *)scheduledTimerWithTimeInterval:(NSTimeInterval)ti target:(id)t
                                   selector:(SEL)sel userInfo:(id)ui repeats:(BOOL)rep;
- (void)invalidate;
@end

@interface NSMethodSignature : NSObject
@end
@interface NSInvocation : NSObject
@property (assign) id target;
@property (assign) SEL selector;
+ (NSInvocation *)invocationWithMethodSignature:(NSMethodSignature *)sig;
- (void)setArgument:(void *)arg atIndex:(NSInteger)idx;
- (void)getReturnValue:(void *)ret;
- (void)invoke;
@end

@interface NSException : NSObject
@end

NSString *NSStringFromClass(Class cls);
SEL NSSelectorFromString(NSString *name);

#endif

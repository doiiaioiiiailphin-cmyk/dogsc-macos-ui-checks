// Optional compatibility target for CARenderer on virtual Macs without Metal.
// No paths, shaders or app rendering code. Only create/read the framebuffer.
#ifndef DOGSC_FILM_GL_H
#define DOGSC_FILM_GL_H
#define GL_SILENCE_DEPRECATION
#include <OpenGL/OpenGL.h>
#include <OpenGL/gl.h>
#include <OpenGL/glext.h>

static inline void *filmCreateGL(int width, int height) {
    CGLPixelFormatAttribute attributes[] = {
        kCGLPFAColorSize, (CGLPixelFormatAttribute)32,
        kCGLPFAAlphaSize, (CGLPixelFormatAttribute)8,
        (CGLPixelFormatAttribute)0
    };
    CGLPixelFormatObj format = NULL;
    GLint number = 0;
    if (CGLChoosePixelFormat(attributes, &format, &number) != kCGLNoError || !format) return NULL;
    CGLContextObj context = NULL;
    CGLError error = CGLCreateContext(format, NULL, &context);
    CGLDestroyPixelFormat(format);
    if (error != kCGLNoError || !context) return NULL;
    if (CGLSetCurrentContext(context) != kCGLNoError) {
        CGLDestroyContext(context);
        return NULL;
    }
    GLuint fbo = 0, buffer = 0;
    glGenFramebuffersEXT(1, &fbo);
    glGenRenderbuffersEXT(1, &buffer);
    glBindFramebufferEXT(GL_FRAMEBUFFER_EXT, fbo);
    glBindRenderbufferEXT(GL_RENDERBUFFER_EXT, buffer);
    glRenderbufferStorageEXT(GL_RENDERBUFFER_EXT, GL_RGBA8, width, height);
    glFramebufferRenderbufferEXT(GL_FRAMEBUFFER_EXT, GL_COLOR_ATTACHMENT0_EXT, GL_RENDERBUFFER_EXT, buffer);
    if (glCheckFramebufferStatusEXT(GL_FRAMEBUFFER_EXT) != GL_FRAMEBUFFER_COMPLETE_EXT) {
        CGLSetCurrentContext(NULL);
        CGLDestroyContext(context);
        return NULL;
    }
    glDrawBuffer(GL_COLOR_ATTACHMENT0_EXT);
    glReadBuffer(GL_COLOR_ATTACHMENT0_EXT);
    glViewport(0, 0, width, height);
    glMatrixMode(GL_PROJECTION);
    glLoadIdentity();
    glOrtho(0, width, 0, height, -1, 1);
    glMatrixMode(GL_MODELVIEW);
    glLoadIdentity();
    return context;
}

static inline void filmClearGL(void *context) {
    CGLSetCurrentContext((CGLContextObj)context);
    glClearColor(0, 0, 0, 0);
    glClear(GL_COLOR_BUFFER_BIT);
}

static inline int filmReadGL(int width, int height, void *dest) {
    glPixelStorei(GL_PACK_ALIGNMENT, 1);
    glReadPixels(0, 0, width, height, GL_BGRA, GL_UNSIGNED_BYTE, dest);
    glFinish();
    return (int)glGetError();
}

static inline void filmReleaseGL(void *context) {
    CGLSetCurrentContext(NULL);
    CGLDestroyContext((CGLContextObj)context);
}
#endif

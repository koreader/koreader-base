/*
 * OMAP3EP FB user-space visible declarations (area update subset).
 *
 * From omap3epfb-user.h, Nook Simple Touch kernel:
 * https://github.com/felixhaedicke/nst-kernel/blob/3f80ffb91284341742a9fa9fc1fedadf029c604d/src/drivers/video/omap3ep/omap3epfb-user.h
 *
 * Copyright (C) 2009 Dimitar Dimitrov, Vladimir Krushkin, MM Solutions.
 * All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions are met:
 *	1. Redistributions of source code must retain the above copyright
 *	   notice, this list of conditions and the following disclaimer.
 *	2. Redistributions in binary form must reproduce the above copyright
 *	   notice, this list of conditions and the following disclaimer in
 *	   the documentation and/or other materials provided with the
 *	   distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY <COPYRIGHT HOLDER> ``AS IS'' AND ANY EXPRESS
 * OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
 * WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
 * DISCLAIMED. IN NO EVENT SHALL <COPYRIGHT HOLDER> OR CONTRIBUTORS BE LIABLE
 * FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
 * DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR
 * SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER
 * CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT
 * LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY
 * OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF
 * SUCH DAMAGE.
 *
 * The views and conclusions contained in the software and documentation are
 * those of the authors and should not be interpreted as representing official
 * policies, either expressed or implied, of MMS.
 */

#ifndef OMAP3EPFB_USER_H
#define OMAP3EPFB_USER_H

#include <linux/ioctl.h>

#define OMAP3EPFB_WVFID_GC 0
#define OMAP3EPFB_WVFID_GU 1
#define OMAP3EPFB_WVFID_DU 2
#define OMAP3EPFB_WVFID_A2 3
#define OMAP3EPFB_WVFID_GL 4
#define OMAP3EPFB_WVFID_X1 5
#define OMAP3EPFB_WVFID_X2 6
#define OMAP3EPFB_WVFID_VU 128
#define OMAP3EPFB_WVFID_AUTO 256

#define OMAP3EPFB_THRESHOLD_GRAY 0

struct omap3epfb_update_area {
    unsigned int x0;        /* area's horizontal position */
    unsigned int y0;        /* area's vertical position */
    unsigned int x1;        /* area last horizontal pixel */
    unsigned int y1;        /* area last vertical pixel */
    unsigned int wvfid;     /* waveform ID */
    unsigned int threshold; /* threshold for BW images */
};

#define OMAP3EPFB_IO_REQ_AREA_UPDATE _IOWR('O', 0x83, struct omap3epfb_update_area)

#endif /* OMAP3EPFB_USER_H */

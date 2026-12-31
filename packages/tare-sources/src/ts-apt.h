/* SPDX-License-Identifier: MIT */

#pragma once

#include <glib.h>

#include "ts-source.h"
#include "ts-system.h"

/* Whether apt can read its sources. It needs neither the network nor an administrator.
 * When it cannot, reason, which may be NULL, is the line in which apt says why. */
gboolean	 ts_apt_can_read	(const TsPaths	 *paths,
					 char		**reason);

/* Downloads the lists of one source, on or off, into a temporary folder, with nothing else that this computer
 * has. Fails with TS_ERROR_DOWNLOAD and apt's reason when it cannot be reached, is not signed with its key, or
 * takes more than two minutes. describes_apps is whether it has data about apps, for a store to show. */
gboolean	 ts_apt_try		(const TsPaths	 *paths,
					 const TsEntry	 *entry,
					 gboolean	 *describes_apps,
					 GError		**error);

/* Updates the lists of every source. While another program has apt's lock it tries again, as often as the paths
 * say, and then fails with TS_ERROR_BUSY. For any other failure it is TS_ERROR_FAILED, with apt's lines. A source
 * that cannot be reached is not a failure. */
gboolean	 ts_apt_update		(const TsPaths	 *paths,
					 GError		**error);

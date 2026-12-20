// Package badlint is a lint-go fixture whose error is ignored.
package badlint

import "os"

// Remove deletes path and drops the error.
func Remove(path string) {
	os.Remove(path)
}

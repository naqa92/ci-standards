// Package vuln is a lint-go fixture that calls a vulnerable golang.org/x/text function.
package vuln

import "golang.org/x/text/language"

// Parse parses an Accept-Language header.
func Parse(header string) error {
	_, _, err := language.ParseAcceptLanguage(header)
	return err
}
